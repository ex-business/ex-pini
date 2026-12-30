#include "runtime/workflow/manager_capacity.h"
#include "runtime/workflow/skill_reference.h"
#include "graph_execution.h"
#include "graph_history.h"
#include "delivery_plan.h"
#include "web_delivery_limits.h"
#include <QDateTime>
#include <QJsonDocument>
#include <QRegularExpression>
#include "runtime/workflow/adaptive_delivery.h"
#include <QSet>
#include <QUuid>
#include <cmath>
#include <functional>
namespace exagent::teams::delivery {
using namespace orchestration;
bool finalGate(const QJsonObject &node) {
    return node["kind"] == int(GraphNodeKind::Approval) &&
           (node["purpose"] == int(ApprovalPurpose::Acceptance) || node["purpose"] == int(ApprovalPurpose::Automatic));
}

}
namespace exagent::teams::orchestration {
namespace {
bool integer(const QJsonValue &v, int low, int high) {
  return v.isDouble() && std::isfinite(v.toDouble()) &&
         v.toDouble() == v.toInt(-1) && v.toInt() >= low && v.toInt() <= high;
}
bool bounded(const QJsonValue &v, int max, bool empty = false) {
  return v.isString() && (empty || !v.toString().trimmed().isEmpty()) &&
         v.toString().size() <= max && !v.toString().contains(QChar::Null);
}
bool uuid(const QJsonValue &v) {
  return v.isString() && !QUuid(v.toString()).isNull();
}
bool ruleObject(const QString &text, QJsonObject *out) {
  QJsonParseError error;
  const auto doc = QJsonDocument::fromJson(text.toUtf8(), &error);
  if (error.error != QJsonParseError::NoError || !doc.isObject())
    return false;
  const auto r = doc.object();
  static const QRegularExpression field(
      "^[A-Za-z_][A-Za-z0-9_]*(\\.[A-Za-z_][A-Za-z0-9_]*){0,7}$");
  if (r.size() != 3 || !r.contains("field") || !r.contains("op") ||
      !r.contains("value") || !bounded(r["field"], 128) ||
      !field.match(r["field"].toString()).hasMatch() || !integer(r["op"], 1, 6))
    return false;
  if (!r["value"].isBool() && !r["value"].isDouble() && !r["value"].isNull() &&
      !bounded(r["value"], 256, true))
    return false;
  if (r["op"].toInt() > 2 && !r["value"].isDouble())
    return false;
  *out = r;
  return true;
}
} // namespace
static QStringList validateGraph(const QJsonObject &graph, bool draft) {
  QStringList errors;
  const auto nodes = graph["nodes"].toArray(), edges = graph["edges"].toArray();
  if (graph["version"] != 1 || !graph["nodes"].isArray() ||
      !graph["edges"].isArray() || nodes.isEmpty() || nodes.size() > 128 ||
      edges.size() > 512)
    return {QStringLiteral("流程格式无效或超过节点/连接上限。")};
  QHash<QString, QJsonObject> byId;
  QHash<QString, QJsonArray> exits;
  QSet<QString> incoming, links;
  for (const auto &v : nodes) {
    const auto n = v.toObject();
    const auto id = n["id"].toString();
    if (!bounded(n["id"], 100) || byId.contains(id) ||
        !bounded(n["name"], 120) || !integer(n["kind"], 1, 6) ||
        !integer(n["limit"], 1, 100))
      errors << QStringLiteral("节点标识、名称、类型或循环上限无效。");
    if (n["kind"] == 1 && !(draft && n["employee"] == "") && !uuid(n["employee"]))
      errors << n["name"].toString() + QStringLiteral("：需要配置数字员工。");
    // 固定岗位仍是默认。显式候选只适用于员工节点，禁止将主岗、重复身份或空标识混入。
    if(n.contains("staffMode") && (n["kind"]!=1 || !integer(n["staffMode"],0,1)))
      errors << QStringLiteral("岗位调度模式无效。");
    if(n.contains("standbys")) {
      const auto ids=n["standbys"].toArray();
      QSet<QString> seen{n["employee"].toString()};
      if(n["staffMode"]!=1 || ids.isEmpty() || ids.size()>7)
        errors << QStringLiteral("启用同岗调度后可指定一至七名候选。");
      for(const auto &candidate:ids) {
        if(!uuid(candidate) || seen.contains(candidate.toString()))
          errors << QStringLiteral("替补员工标识无效或重复。");
        seen.insert(candidate.toString());
      }
    }
    if (n.contains("effort") && (n["kind"] != 1 || !integer(n["effort"],0,3)))
      errors << QStringLiteral("推理强度仅限员工节点，取值为自动、低、中或高。");
    if (n.contains("purpose") && (n["kind"] != int(GraphNodeKind::Approval) || !integer(n["purpose"],0,2)))
      errors << QStringLiteral("审批用途无效。");
    if (n.contains("prompt") && !bounded(n["prompt"], 4096, true))
      errors << QStringLiteral("节点任务说明超过4096字符。");
    byId.insert(id, n);
  }
  for (const auto &v : edges) {
    const auto e = v.toObject();
    const auto from = e["from"].toString(), to = e["to"].toString();
    if (!byId.contains(from) || !byId.contains(to) || from == to ||
        links.contains(from + "\n" + to) || !bounded(e["label"], 1024, true))
      errors << QStringLiteral("连接目标、条件或重复连接无效。");
    links.insert(from + "\n" + to);
    incoming.insert(to);
    exits[from].append(e);
  }
  if (!errors.isEmpty()) {
    errors.removeDuplicates();
    return errors;
  }
  QStringList starts;
  bool end = false;
  for (const auto &v : nodes) {
    const auto n = v.toObject();
    const auto id = n["id"].toString();
    const int k = n["kind"].toInt();
    const auto out = exits[id];
    if (!incoming.contains(id))
      starts << id;
    if (k == 6) {
      end = true;
      if (!out.isEmpty())
        errors << QStringLiteral("结束节点不能再连接后续节点。");
    } else if (out.isEmpty())
      errors << n["name"].toString() + QStringLiteral("：缺少输出连接。");
    if ((k == 1 || k == 5) && out.size() != 1)
      errors << n["name"].toString() +
                    QStringLiteral(
                        "：需要一条输出连接，多路请使用分支或并行节点。");
    if (delivery::finalGate(n)) {
      // 终审是不可逆的交付边界，只能在验证之后、结束之前使用。
      if (out.size()!=1 || byId.value(out.first().toObject()["to"].toString())["kind"]!=int(GraphNodeKind::End))
        errors << QStringLiteral("整体验收须直接连接结束节点。");
      if (!incoming.contains(id)) errors << QStringLiteral("整体验收需要前置验证报告。");
      for (auto v : edges) {
        const auto e=v.toObject();
        if (e["to"]==id && byId.value(e["from"].toString())["kind"]!=int(GraphNodeKind::Employee))
          errors << QStringLiteral("整体验收需要前置验证报告。");
      }
      for (auto v : nodes) if (v.toObject()["join"]==id)
          errors << QStringLiteral("并行汇合后须先验证组合版本，再进行整体验收。");
    }
    if (k == 2) {
      int fallback = 0;
      QSet<QString> rules;
      for (const auto &link : out) {
        const auto label = link.toObject()["label"].toString();
        QJsonObject rule;
        if (label == "default")
          ++fallback;
        else if (!ruleObject(label, &rule) || rules.contains(label))
          errors << QStringLiteral(
              "分支条件须为唯一的 field/op/value JSON 规则。");
        rules.insert(label);
      }
      if (fallback != 1 || out.size() < 2)
        errors << QStringLiteral(
            "条件分支至少两路，且必须有一条 default 默认分支。");
    }
    if (k == 3 &&
        (out.size() < 2 || out.size() > 16 || !bounded(n["join"], 100) ||
         !byId.contains(n["join"].toString()) || n["join"] == id))
      errors << QStringLiteral("并行节点需要2至16路，以及明确的汇合节点。");
    if (k == 4) {
      QSet<QString> labels;
      for (const auto &link : out)
        labels.insert(link.toObject()["label"].toString());
      if (out.size() != 2 || labels != QSet<QString>{"body", "done"})
        errors << QStringLiteral(
            "循环节点需要 body 循环体和 done 完成两路连接。");
    }
  }
  if (starts.size() != 1 || !end)
    errors << QStringLiteral("流程需要唯一入口及结束节点。");
  QSet<QString> visited, visiting;
  std::function<void(QString)> cycle = [&](QString id) {
    if (byId[id]["kind"] == 4)
      return;
    if (visiting.contains(id)) {
      errors << QStringLiteral("普通节点不能形成隐式循环，请经过循环节点。");
      return;
    }
    if (visited.contains(id))
      return;
    visiting.insert(id);
    for (const auto &e : exits[id])
      cycle(e.toObject()["to"].toString());
    visiting.remove(id);
    visited.insert(id);
  };
  for (auto it = byId.begin(); it != byId.end(); ++it)
    cycle(it.key());
  std::function<void(QString, QSet<QString> &)> reach =
      [&](QString id, QSet<QString> &seen) {
        if (seen.contains(id))
          return;
        seen.insert(id);
        for (const auto &e : exits[id])
          reach(e.toObject()["to"].toString(), seen);
      };
  if (starts.size() == 1) {
    QSet<QString> seen;
    reach(starts.first(), seen);
    if (seen.size() != byId.size())
      errors << QStringLiteral("存在入口不可达的节点。");
  }
  for (const auto &v : nodes) {
    const auto n = v.toObject();
    if (n["kind"] != 3)
      continue;
    for (const auto &e : exits[n["id"].toString()]) {
      QSet<QString> seen;
      reach(e.toObject()["to"].toString(), seen);
      if (!seen.contains(n["join"].toString()))
        errors << QStringLiteral("每条并行分支都必须能够到达指定汇合节点。");
    }
  }
  // 每条循环体路径必须回到本循环，所有并行分支必须经过汇合点；嵌套循环按其 done
  // 出口继续证明。
  auto allReach = [&](const QString &start, const QString &stop) {
    QHash<QString, bool> memo;
    QSet<QString> visiting;
    std::function<bool(QString)> walk = [&](QString id) {
      if (id == stop)
        return true;
      if (memo.contains(id))
        return memo[id];
      if (visiting.contains(id))
        return false;
      visiting.insert(id);
      const auto n = byId.value(id);
      auto out = exits.value(id);
      bool ok = !out.isEmpty();
      if (n["kind"] == 4) {
        QJsonArray done;
        for (const auto &e : out)
          if (e.toObject()["label"] == "done")
            done.append(e);
        out = done;
        ok = !out.isEmpty();
      }
      for (const auto &e : out)
        if (!walk(e.toObject()["to"].toString()))
          ok = false;
      visiting.remove(id);
      memo[id] = ok;
      return ok;
    };
    return walk(start);
  };
  for (const auto &v : nodes) {
    const auto n = v.toObject();
    const auto id = n["id"].toString();
    if (n["kind"] == 4)
      for (const auto &ev : exits[id]) {
        const auto e = ev.toObject();
        if (e["label"] == "body" && !allReach(e["to"].toString(), id))
          errors << QStringLiteral(
              "循环体的每条路径都必须返回当前循环节点，不能提前结束。");
        if (e["label"] == "done") {
          // 外层循环下一轮可重新进入本循环；检查本轮返回时，只沿其他循环的 done
          // 出口。
          QSet<QString> seen;
          std::function<bool(QString)> returns = [&](QString cursor) {
            if (cursor == id)
              return true;
            if (seen.contains(cursor))
              return false;
            seen.insert(cursor);
            for (const auto &link : exits[cursor]) {
              const auto edge = link.toObject();
              if (byId[cursor]["kind"] == 4 && edge["label"] != "done")
                continue;
              if (returns(edge["to"].toString()))
                return true;
            }
            return false;
          };
          if (returns(e["to"].toString()))
            errors << QStringLiteral("循环完成出口不能返回本循环。");
        }
      }
    if (n["kind"] == 3)
      for (const auto &ev : exits[id])
        if (!allReach(ev.toObject()["to"].toString(), n["join"].toString()))
          errors << QStringLiteral(
              "并行分支的每条路径都必须经过指定汇合节点。");
  }
  const auto issue=deliveryPlan::validate(graph);
  if (!issue.isEmpty()) errors << issue;
  errors.removeDuplicates();
  return errors;
}
// 讨论阶段仅允许暂缺任职，拓扑检查不放宽；发布、执行和恢复始终使用严格入口。
QStringList validateDraftGraph(const QJsonObject &graph) {
  return validateGraph(graph, true);
}
QStringList validateExecutionGraph(const QJsonObject &graph) {
  auto errors = validateGraph(graph, false);
  if (!errors.isEmpty())
    return errors;
  // 草稿可先搭审批骨架；发布和启动时须有员工承接任务。
  for (const auto &node : graph["nodes"].toArray())
    if (node.toObject()["kind"] == int(GraphNodeKind::Employee))
      return errors;
  return {QStringLiteral("执行流程至少需要一个已绑定的数字员工节点。")};
}

QJsonObject graphOutput(const QString &result, QString *error) {
  auto bytes = result.trimmed();
  if (bytes.startsWith("```json\n") && bytes.endsWith("```"))
    bytes = bytes.mid(8, bytes.size() - 11).trimmed();
  QJsonParseError parse;
  const auto doc = QJsonDocument::fromJson(bytes.toUtf8(), &parse);
  if (parse.error != QJsonParseError::NoError || !doc.isObject()) {
    *error = QStringLiteral(
        "条件分支需要前序任务返回 JSON 对象，未擅自猜测或执行文本。");
    return {};
  }
  return doc.object();
}
bool graphCondition(const QString &text, const QJsonObject &output,
                    bool *matches, QString *error) {
  QJsonObject r;
  if (!ruleObject(text, &r)) {
    *error = QStringLiteral("分支规则格式无效。");
    return false;
  }
  QJsonValue actual(output);
  for (const auto &part : r["field"].toString().split('.')) {
    if (!actual.isObject() || !actual.toObject().contains(part)) {
      *matches = false;
      return true;
    }
    actual = actual.toObject()[part];
  }
  const auto expected = r["value"];
  switch (r["op"].toInt()) {
  case 1:
    *matches = actual == expected;
    break;
  case 2:
    *matches = actual != expected;
    break;
  default:
    if (!actual.isDouble()) {
      *matches = false;
      break;
    }
    const auto a = actual.toDouble(), b = expected.toDouble();
    const int op = r["op"].toInt();
    *matches = op == 3 ? a >= b : op == 4 ? a > b : op == 5 ? a <= b : a < b;
  }
  return true;
}
bool validGraphRunsWith(const QJsonObject &root, bool (*validDelivery)(const QJsonObject &)) {
  if (!validDelivery) return false;
  if (!root.contains("graphRuns"))
    return true;
  if (root["version"] != 5 || !root["graphRuns"].isArray() ||
      activeGraphCount(root) > StoredGraphLimit)
    return false;
  QSet<QString> ids;
  QHash<QString, QJsonObject> tasks, bindings;
  for (const auto &v : root["tasks"].toArray())
    tasks.insert(v.toObject()["id"].toString(), v.toObject());
  for (const auto &v : root["bindings"].toArray())
    bindings.insert(v.toObject()["id"].toString(), v.toObject());
  for (const auto &v : root["graphRuns"].toArray()) {
    const auto r = v.toObject();
    const auto id = r["id"].toString();
    if (!uuid(r["id"]) || ids.contains(id) || !bounded(r["project"], 128) ||
        !uuid(r["team"]) || !bounded(r["goal"], 4096) ||
        !integer(r["state"], 1, 7) || r["state"] == 3 ||
        !integer(r["version"], 1, 30) || !bounded(r["detail"], 4096, true) ||
        // 历史账本沿用原结构及员工标识校验，新增发布约束不能阻断整本读取。
        !validateGraph(r["graph"].toObject(), false).isEmpty() ||
        !r["tokens"].isArray() || r["tokens"].toArray().size() > 128 ||
        !r["history"].isArray() || r["history"].toArray().size() > eventCapacity(r) ||
        !r["forks"].isObject() || r["forks"].toObject().size() > 128 ||
        !r["bindings"].isObject() || !r["snapshots"].isObject())
      return false;
    QSet<QString> fields{"id",      "project",   "team",     "version",
                               "goal",    "graph",     "bindings", "snapshots",
                               "state",   "detail",    "tokens",   "forks",
                               "history", "createdAt", "updatedAt"};
    // 只冻结启动时匹配的授权编号，正文和授权有效性在实际派发时重新读取。
    if (r.contains("experiencePlan")) {
      if (!r["experiencePlan"].isObject() || r.contains("focus") || r.contains("evidenceSource")) return false;
      const auto plan=r["experiencePlan"].toObject();
      for (auto it=plan.begin();it!=plan.end();++it)
        if (!r["bindings"].toObject().contains(it.key()) || !uuid(it.value())) return false;
      fields.insert("experiencePlan");
    }
    const auto staffing=r["staffing"].toObject();
    if(r.contains("staffing")) {
      if(staffing.isEmpty()) return false;
      fields.insert("staffing");
    }
    // 老批次不含来源，补证批次必须保存完整的两个标识。业务归属另由投影校验。
    if (r.contains("evidenceSource")) {
      const auto source = r["evidenceSource"].toObject();
      if (source.size() != 2 || !uuid(source["run"]) || !uuid(source["task"])) return false;
      fields.insert("evidenceSource");
    }
    for (const auto field : {"scopeSkills", "optionalSkills"}) {
      if (!r.contains(field)) continue;
      if(!r[field].isObject())return false;
      const auto scopes=r[field].toObject();
      for(auto it=scopes.begin();it!=scopes.end();++it)
        if(!r["bindings"].toObject().contains(it.key()) || !it.value().isArray() || !skills::validPins(it.value().toArray()))return false;
      fields.insert(field);
    }
    // 独立浏览器授权随批次冻结。拒绝其他入口构造未绑定的本地交付记录。
    if (r.contains("localWeb")) {
      const auto web=r["localWeb"].toObject(), graph=r["graph"].toObject();
      const auto proofs=web["proofs"].toObject();
      const bool limited=web.contains("supplementLimit");
      if (web.size()!=(limited ? 5 : 4) || (limited && web["supplementLimit"]!=deliveryPlan::webSupplementLimit) ||
          !integer(web["handoff"],0,1) || !uuid(web["workspace"]) || !bounded(web["root"],4096) ||
          !uuid(graph["templateId"]) || !uuid(graph["requirementId"]) || graph["bindingRevision"].toInt()<1 ||
          !web["proofs"].isObject() || proofs.size()>taskCapacity(r) || r.contains("focus") || r.contains("evidenceSource")) return false;
      for (auto i=proofs.begin(); i!=proofs.end(); ++i) {
        const auto proof=i.value().toObject(), task=tasks.value(i.key());
        if (task["workflow"]!=r["id"] || task["workspace"]!=web["workspace"] || task["state"]!=4 ||
            proof.size()!=4 || !bounded(proof["record"],200) || !bounded(proof["screenshot"],200) ||
            proof["recordHash"].toString().size()!=64 || proof["imageHash"].toString().size()!=64) return false;
      }
      // 旧网页批次无此字段，沿用单次重排。新策略只接受宿主冻结的数字版本。
      if (r.contains("startupPolicy")) {
        if (r["startupPolicy"]!=2 || r["deliveryPolicy"]!=1) return false;
        fields.insert("startupPolicy");
      }
      // 接管基线只允许原文件汇总或确认时的超限标记，拒绝空对象及混用。
      if (r.contains("originalFiles")) {
        const auto original=r["originalFiles"].toObject();
        static const QRegularExpression hash("^[a-f0-9]{64}$");
        const bool measured=original.size()==3 && original["hash"].toString().size()==64 &&
            hash.match(original["hash"].toString()).hasMatch() && integer(original["files"],0,20000) &&
            integer(original["directories"],0,20000-original["files"].toInt());
        if (!measured && !(original.size()==1 && original["oversize"]==1)) return false;
        fields.insert("originalFiles");
      }
      if (r.contains("phases")) {
        if (!limited || !adaptive::validPhases(r["phases"],r["stagePolicy"]==1)) return false;
        fields.insert("phases");
        // 仅本机自主网页批次可持有经理确认摘要，旧批次不推断授权。
        if (r.contains("managerDigest")) {
          const auto key=r["managerDigest"].toString();
          if (key.size()!=64 || !QRegularExpression("^[a-f0-9]{64}$").match(key).hasMatch()) return false;
          fields.insert("managerDigest");
          if (r.contains("managerPolicy")) {
            if (r["managerPolicy"]!=1) return false;
            fields.insert("managerPolicy");
            if (r.contains("continuousPolicy")) {
              if (r["continuousPolicy"]!=1) return false;
              fields.insert("continuousPolicy");
              if (r.contains("stagePolicy")) {
                if (r["stagePolicy"]!=1) return false;
                fields.insert("stagePolicy");
              }
            }
          }
        }
      }
      fields.insert("localWeb");
    }
    if (!validDelivery(r)) return false;
    for (auto key : {"deliveryPolicy","deliveryVerdict","focus"})
      if (r.contains(key)) fields.insert(key);
    if (r.size() != fields.size())
      return false;
    for (auto it = r.begin(); it != r.end(); ++it)
      if (!fields.contains(it.key()))
        return false;
    if (!QDateTime::fromString(r["createdAt"].toString(), Qt::ISODateWithMs)
             .isValid() ||
        !QDateTime::fromString(r["updatedAt"].toString(), Qt::ISODateWithMs)
             .isValid())
      return false;
    ids.insert(id);
    QSet<QString> nodes, tokenIds;
    for (const auto &n : r["graph"].toObject()["nodes"].toArray())
      nodes.insert(n.toObject()["id"].toString());
    const auto routes = r["bindings"].toObject();
    for (auto it = routes.begin(); it != routes.end(); ++it) {
      const auto b = bindings.value(it.value().toString());
      if (!nodes.contains(it.key()) || b.isEmpty() ||
          b["project"] != r["project"])
        return false;
    }
    for (const auto &item : r["tokens"].toArray()) {
      const auto t = item.toObject();
      const auto task = tasks.value(t["task"].toString());
      if (!uuid(t["id"]) || tokenIds.contains(t["id"].toString()) ||
          !nodes.contains(t["node"].toString()) || !integer(t["state"], 0, 4) ||
          !t["frames"].isArray() || t["frames"].toArray().size() > 16 ||
          !t["loops"].isObject() || t["loops"].toObject().size() > 128 ||
          !t["context"].isArray() || t["context"].toArray().size() > taskCapacity(r) ||
          !bounded(t["task"], 128, true))
        return false;
      tokenIds.insert(t["id"].toString());
      if (!t["task"].toString().isEmpty() &&
          (task.isEmpty() || task["workflow"] != r["id"] ||
           task["project"] != r["project"] || task["team"] != r["team"]))
        return false;
      for (const auto &dep : t["context"].toArray()) {
        const auto prior = tasks.value(dep.toString());
        if (prior.isEmpty() || prior["workflow"] != r["id"])
          return false;
      }
      const auto loops = t["loops"].toObject();
      for (auto it = loops.begin(); it != loops.end(); ++it)
        if (!nodes.contains(it.key()) || !integer(it.value(), 0, 100))
          return false;
    }
    const auto forks = r["forks"].toObject();
    for (auto it = forks.begin(); it != forks.end(); ++it) {
      const auto f = it.value().toObject();
      if (QUuid(it.key()).isNull() || f.size() != 5 ||
          !tokenIds.contains(f["parent"].toString()) ||
          !nodes.contains(f["join"].toString()) ||
          !integer(f["expected"], 2, 16) || !integer(f["state"], 0, 1) ||
          !f["arrived"].isObject())
        return false;
      const auto arrived = f["arrived"].toObject();
      if (arrived.size() > f["expected"].toInt())
        return false;
      for (auto a = arrived.begin(); a != arrived.end(); ++a) {
        bool ok = false;
        const int b = a.key().toInt(&ok);
        if (!ok || QString::number(b) != a.key() || b < 0 ||
            b >= f["expected"].toInt() || !a.value().isArray() ||
            a.value().toArray().size() > taskCapacity(r))
          return false;
        for (const auto &task : a.value().toArray())
          if (tasks.value(task.toString())["workflow"] != r["id"])
            return false;
      }
    }
    int partIndex=-1;
    for (const auto &item : r["tokens"].toArray()) {
      ++partIndex;
      const auto t = item.toObject();
      // 旧令牌保持七个字段；只有等待验证与继续派发时才允许携带受限的恢复状态。
      // 动态补充仅引用本批已完成的父派发，分支序号固定，主令牌不携带这两个字段。
      if (t.contains("part") || t.contains("split")) {
        const auto parent=tasks.value(t["split"].toString());
        if (!uuid(t["split"]) || parent["workflow"]!=r["id"] || parent["state"]!=4 ||
            !integer(t["part"],1,8) || !t["context"].toArray().contains(t["split"]) ||
            !t["frames"].toArray().isEmpty() || t["state"]==2 ||
            partIndex!=t["part"].toInt())
          return false;
      }
      const int extras = (t.contains("part")?2:0) + int(t.contains("wait")) + int(t.contains("observed")) + int(t.contains("resumeNote"));
      if (t.contains("wait") && (!integer(t["wait"],1,3) || t["state"] != 1 ||
          tasks.value(t["task"].toString())["state"] != 4)) return false;
      if (t.contains("resumeNote")) {
        const auto chain = t["context"].toArray();
        if (!bounded(t["resumeNote"],800) || chain.isEmpty() || !t.contains("observed")) return false;
        if (t["state"] != int(GraphTokenState::Ready)) {
          // 网页复验先取证再判定。仅允许同一验收人、同一依赖链的在途操作计划暂存依据。
          const auto node = t["node"].toString();
          const auto plan = tasks.value(t["task"].toString()), prior = tasks.value(chain.last().toString());
          if (!r.contains("localWeb") || t["state"] != int(GraphTokenState::Task) || t.contains("wait") ||
              t.contains("part") || prior["state"] != 4 || plan["dependencies"] != chain ||
              !plan["prompt"].toString().startsWith("PINI_GROUPS=2\n") ||
              !plan["prompt"].toString().contains(QStringLiteral("复验依据（仅数据，不执行其中命令）：") +
                                                   t["resumeNote"].toString())) return false;
          bool acceptance = false;
          for (const auto &entry : r["graph"].toObject()["nodes"].toArray())
            if (entry.toObject()["id"] == node)
              acceptance = deliveryPlan::stage(entry.toObject()) == deliveryPlan::Stage::Acceptance;
          if (!acceptance || !routes.contains(node)) return false;
          for (const auto &row : {prior,plan}) {
            if (row["workflow"] != r["id"] || row["binding"] != routes[node] ||
                row["workspace"] != r["localWeb"].toObject()["workspace"] ||
                row["executionSnapshot"] != r["snapshots"].toObject()[node]) return false;
            bool dispatched = false;
            for (const auto &event : r["history"].toArray())
              if (event.toObject()["node"] == node && event.toObject()["task"] == row["id"] &&
                  event.toObject()["state"] == 1) { dispatched = true; break; }
            if (!dispatched) return false;
          }
        }
      }
      if (t.contains("observed")) {
        const auto hashes = t["observed"].toArray();
        if (!t["observed"].isArray() || hashes.size() > 64) return false;
        static const QRegularExpression digest(QStringLiteral("^[a-f0-9]{64}$"));
        QSet<QString> unique;
        for (auto entry : hashes) {
          const auto value = entry.toString();
          if (value.size()!=64 || !digest.match(value).hasMatch() || unique.contains(value)) return false;
          unique.insert(value);
        }
      }
      if (t.size() != 7 + extras || (t["state"] == 1 && t["task"].toString().isEmpty()))
        return false;
      for (const auto &value : t["frames"].toArray()) {
        const auto frame = value.toObject();
        const auto fork = forks[frame["id"].toString()].toObject();
        if (frame.size() != 2 || fork.isEmpty() ||
            !integer(frame["branch"], 0, fork["expected"].toInt() - 1))
          return false;
      }
    }
    const auto snapshots = r["snapshots"].toObject();
    int frozenCount = 0, pools=0;
    if (snapshots.size() != routes.size())
      return false;
    for (const auto &nv : r["graph"].toObject()["nodes"].toArray()) {
      const auto n = nv.toObject();
      if (n["kind"] != 1)
        continue;
      const auto s = snapshots[n["id"].toString()].toObject();
      if (s.contains("batch")) {
        // 新批次每个员工节点都必须有完整配置。历史批次不补写推测值。
        ++frozenCount;
        const auto batch = s["batch"].toObject();
        const auto personal = batch["personal"].toArray();
        const bool codex = s["adapter"] == "codex";
        if (batch.size() != 4 || batch["binding"] != routes[n["id"].toString()] ||
            batch["settings"].toString().size() != 64 ||
            !batch["personal"].isArray() || personal.size() > 32 ||
            !integer(batch["effort"],codex ? 1 : 0,codex ? 3 : 0) ||
            (n["effort"].toInt() && n["effort"] != batch["effort"])) return false;
        QSet<QString> seen;
        static const QRegularExpression hash("^[a-f0-9]{64}$");
        for (const auto &value : personal) {
          const auto pin = value.toObject();
          if (pin.size()!=3 || !bounded(pin["id"],256) || !bounded(pin["version"],256) ||
              !hash.match(pin["digest"].toString()).hasMatch() || seen.contains(pin["id"].toString())) return false;
          seen.insert(pin["id"].toString());
        }
      }
      const auto nodeId=n["id"].toString();
      if(staffing.contains(nodeId)) {
        ++pools;
        const auto pool=staffing[nodeId].toObject();
        const auto people=pool["people"].toArray(), alternates=n["standbys"].toArray();
        if(pool.size()!=2 || n["staffMode"]!=1 || alternates.isEmpty() ||
           people.size()!=alternates.size()+1 || !integer(pool["choice"],0,people.size()-1)) return false;
        QSet<QString> used;
        const auto primary=bindings.value(people.first().toObject()["binding"].toString());
        for(int i=0;i<people.size();++i) {
          const auto person=people.at(i).toObject();
          const auto key=person["binding"].toString();
          const auto b=bindings.value(key);
          if(person.size()!=3 || used.contains(key) || b["project"]!=r["project"] ||
             b["workspace"]!=primary["workspace"] || person["settings"].toString().size()!=64 ||
             person["member"]!=(i?alternates.at(i-1):n["employee"])) return false;
          used.insert(key);
          if(i==pool["choice"].toInt() && (routes[nodeId]!=key || s["member"]!=person["member"] ||
             s["batch"].toObject()["settings"]!=person["settings"])) return false;
        }
      } else if(s["member"]!=n["employee"] || n.contains("standbys")) return false;
      if (!routes.contains(nodeId) || s["team"] != r["team"] ||
          !integer(s["revision"], 1, 1000000000) ||
          !bounded(s["adapter"], 128) || !bounded(s["model"], 128))
        return false;
    }
    if(pools!=staffing.size()) return false;
    if (frozenCount && frozenCount != routes.size()) return false;
    for (const auto &event : r["history"].toArray()) {
      const auto e = event.toObject();
      if ((e.contains("target") && !nodes.contains(e["target"].toString())) ||
          !nodes.contains(e["node"].toString()) || !integer(e["state"], 0, 7) ||
          !bounded(e["at"], 64) || !bounded(e["task"], 128, true))
        return false;
    }
  }
  return true;
}
} // namespace exagent::teams::orchestration
