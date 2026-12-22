#include "plugins/team_directory/orchestration/node_effort.h"
#include "plugins/team_directory/employees/employee_configuration_store.h"
#include "plugins/team_directory/orchestration/delivery/delivery_cycle.h"
#include "plugins/team_directory/projects/project_routes.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "runtime/workflow/graph_execution.h"
#include "skill_catalog.h"

namespace exagent::teams {
using namespace runtime_detail;
namespace {
enum Choice { Pending = 0, Required = 1, Optional = 2, Excluded = 3 };
QString roleOf(const QJsonObject &directory, const QJsonObject &node) {
  const auto member = find(directory, "members", node["employee"].toString());
  return find(directory, "positions", member["positionId"].toString())["name"]
      .toString();
}
QJsonArray joined(QJsonArray a, const QJsonArray &b) {
  for (const auto &v : b)
    if (!a.contains(v))
      a.append(v);
  return a;
}
} // namespace

// 预览和启动共用真实任职、正文读取、去重和提示词装配。只返回引用和计数，不返回技能或员工记忆正文。
QJsonObject TeamRuntime::resolveNodeSkills(const QJsonObject &catalog,
                                           const QJsonObject &binding,
                                           const LocalAssignmentContext &ctx,
                                           const QString &key,
                                           const QJsonObject &plan,
                                           const QString &prompt, int reserve,
                                           QString *error) {
  const auto employee =
      EmployeeConfigurationStore(rootPath() + "/employee-configurations")
          .read(ctx.execution.memberId, error);
  if (!error->isEmpty())
    return {};
  const auto config =
      EmployeeConfigurationStore::visible(employee, ctx.memoryAccess());
  const auto resolved = skills::resolve(
      catalog, ctx.execution.teamId, ctx.projectId, config["skills"].toArray(),
      freezeExecution(ctx.execution)["skills"].toArray(), key, plan);
  const auto optional = plan["optional"].toArray();
  if (!skills::validPins(optional) ||
      !skills::validPins(plan["required"].toArray())) {
    *error = QStringLiteral("节点技能快照无效，请重新确认绑定。");
    return {};
  }
  QJsonArray rows, pins, candidates;
  QStringList warnings, failures;
  qsizetype personal = 0;
  for (const auto &entry : resolved.rows) {
    const auto scope = entry.label();
    const bool soft = entry.mode == skills::Requirement::Optional;
    const bool scoped = entry.origin != skills::Origin::Employee &&
                        entry.origin != skills::Origin::Position;
    const QJsonValue v(entry.pin);
    auto row = v.toObject();
    const auto id = row["id"].toString();
    QString reason;
    SkillReference actual;
    const auto body =
        readSkill({id, row["version"].toString(), row["digest"].toString()},
                  ctx, &reason, &actual);
    row["installed"] = reason.isEmpty() ? 1 : 0;
    if (reason.isEmpty() &&
        (row["digest"] != actual.digest || row["version"] != actual.version))
      reason = QStringLiteral("安装版本或摘要不匹配");
    if (entry.conflict)
      reason = QStringLiteral("不同来源的版本或摘要冲突");
    if (!reason.isEmpty())
      (soft ? warnings : failures).append(scope + " · " + id + " · " + reason);
    if (entry.origin == skills::Origin::Employee)
      personal += body.size();
    if (!entry.duplicate && !entry.conflict) {
      if (scoped && !soft)
        pins.append(v);
      if (soft)
        candidates.append(v);
      row["selected"] = reason.isEmpty() ? 1 : 0;
    }
    row["scope"] = scope;
    row["mode"] = soft ? Optional : Required;
    row["characters"] = body.size();
    row["reason"] = reason;
    row["origin"] = int(entry.origin);
    row["duplicate"] = entry.duplicate ? 1 : 0;
    rows.append(row);
  }
  if (personal > EmployeeConfigurationStore::SkillCharacterLimit)
    failures.append(QStringLiteral("个人技能正文超过 16000 字符"));
  if (!skills::validPins(pins))
    failures.append(QStringLiteral("必需技能超过引用数量上限"));
  while (pins.size() + candidates.size() > 96 && !candidates.isEmpty())
    warnings.append(
        QStringLiteral("超出引用数量，可选技能已跳过：") +
        candidates.takeAt(candidates.size() - 1).toObject()["id"].toString());
  QJsonObject task{{"binding", binding["id"]},
                   {"project", ctx.projectId},
                   {"prompt", prompt + QString(reserve, ' ')},
                   {"employeeConfiguration", config},
                   {"scopeSkills", pins}};
  QJsonArray accepted;
  if (prompt.size() + reserve > 8192)
    failures.append(QStringLiteral("目标及节点任务超过 8192 字符"));
  if (!failures.isEmpty())
    *error = failures.join("；");
  const auto size =
      error->isEmpty()
          ? preparePrompt(task, ctx, error, candidates, &accepted, &warnings)
                .size()
          : 0;
  // 可选项只有通过实际装配才显示为可用，不能把已安装等同于已选用。
  for (int i = 0; i < rows.size(); ++i) {
    auto row = rows[i].toObject();
    if (row["mode"] != Optional || row["selected"] != 1)
      continue;
    const QJsonObject pin{{"id", row["id"]},
                          {"version", row["version"]},
                          {"digest", row["digest"]}};
    if (accepted.contains(pin))
      continue;
    row["selected"] = 0;
    row["reason"] = error->isEmpty()
                        ? QStringLiteral("可选技能超出当前输入预算，预检跳过")
                        : QStringLiteral("必需输入预检失败，尚未装配");
    rows[i] = row;
  }
  return {{"rows", rows},
          {"required", pins},
          {"optional", candidates},
          {"accepted", accepted},
          {"personal", personal},
          {"personalPins", config["skills"]},
          {"characters", size},
          {"warnings", QJsonArray::fromStringList(warnings)}};
}

namespace {
// 只检查当前项目同一稳定节点标识的记录。模板名与节点标题只用于展示，不能充当绑定依据。
QJsonArray suggestions(const QString &project, const QJsonObject &refs,
                       const QJsonArray &versions, const QJsonObject &library,
                       const QJsonObject &directory, const QJsonObject &node,
                       int source, int target) {
  const auto id = node["id"].toString();
  const auto role = roleOf(directory, node);
  QJsonArray out;
  auto collect = [&](const QJsonObject &graph, const QString &owner,
                     int version, const QJsonObject &plan) {
    auto old = find(graph, "nodes", id);
    if (old["kind"] != 1)
      return;
    const auto previous =
        owner.isEmpty() ? roleOf(directory, old) : old["role"].toString();
    const auto key = skills::nodeKey(project + ":" + owner, version, id);
    const auto saved = plan["nodes"].toObject()[id].toObject();
    const auto direct = refs[key].toArray();
    for (const auto &v : joined(joined(direct, saved["required"].toArray()),
                                saved["optional"].toArray())) {
      QJsonObject item{
          {"node", id},
          {"source", key},
          {"version", version},
          {"template", owner},
          {"from", old["name"]},
          {"to", node["name"]},
          {"previousRole", previous},
          {"role", role},
          {"sameRole", !role.isEmpty() && role == previous ? 1 : 0},
          {"pin", v},
          {"priorMode",
           saved["optional"].toArray().contains(v) ? Optional : Required}};
      item["key"] = digest(item);
      out.append(item);
    }
  };
  // 有明确来源时只继承该版。旧版没有来源记录，再列出同项目的跨模板候选供人工选择。
  if (source > 0) {
    const auto origin = versions.at(source - 1).toObject();
    collect(origin["graph"].toObject(), {}, source,
            origin["skillPlan"].toObject());
    if (origin.contains("skillPlan"))
      return out;
  } else {
    for (int i = versions.size(); i > 0; --i) {
      if (i == target)
        continue;
      const auto origin = versions.at(i - 1).toObject();
      collect(origin["graph"].toObject(), {}, i,
              origin["skillPlan"].toObject());
      if (!out.isEmpty())
        break;
    }
  }
  const auto prefix = "node:" + project + ":";
  for (auto it = refs.begin(); it != refs.end(); ++it) {
    if (!it.key().startsWith(prefix) || !it.key().endsWith(":" + id))
      continue;
    const auto parts = it.key().mid(prefix.size()).split(':');
    if (parts.size() != 3 || parts[0].isEmpty() || parts[2] != id)
      continue;
    const int v = parts[1].toInt();
    collect(routes::version(library, parts[0], v)["graph"].toObject(), parts[0],
            v, {});
  }
  return out;
}
} // namespace

QVariantMap TeamRuntime::workflowSkillReview(const QString &project,
                                             const QVariantMap &request) {
  auto failure = [](const QString &s) { return QVariantMap{{"error", s}}; };
  const auto saved = workflowGraph(project);
  if (saved.contains("error"))
    return failure(saved["error"].toString());
  const auto versions = QJsonArray::fromVariantList(saved["versions"].toList());
  const auto input = QJsonObject::fromVariantMap(request);
  const int version = input.value("version").toInt(0);
  const int source = input.value("sourceVersion").toInt(0);
  const auto owner = input.value("templateId").toString();
  if (version < 0 || (owner.isEmpty() && version > versions.size()) ||
      source < 0 || source > versions.size() ||
      (version &&
       (input.contains("graph") || source || input.contains("choices"))) ||
      (!version && (!owner.isEmpty() || input.contains("node"))))
    return failure(QStringLiteral("请选择有效的来源和目标版本。"));
  QString error;
  const auto library = routes::load(&error);
  if (!error.isEmpty())
    return failure(error);
  QJsonObject release;
  if (!owner.isEmpty()) {
    // 模板只允许从当前项目已绑定的路由解析，不能信任客户端提交的模板图或任职映射。
    const auto config = routes::config(library, project);
    for (const auto &v : config["routes"].toArray()) {
      const auto route = v.toObject();
      if (route["id"] != owner || route["version"] != version)
        continue;
      const auto resolved =
          resolveRoute(project, config, route["intent"].toInt(), &error);
      if (!error.isEmpty())
        return failure(error);
      if (resolved["version"] == version &&
          resolved["graph"].toObject()["templateId"] == owner)
        release["graph"] = resolved["graph"];
      break;
    }
    if (release.isEmpty())
      return failure(QStringLiteral("请先核对此项目已绑定的模板和版本。"));
  } else if (version) {
    release = versions.at(version - 1).toObject();
  }
  const auto graph =
      version ? release["graph"].toObject() : input["graph"].toObject();
  const auto problems = orchestration::validateExecutionGraph(graph);
  if (!problems.isEmpty())
    return failure(problems.join('\n'));
  if (owner.isEmpty() && graph.contains("templateId"))
    return failure(
        QStringLiteral("项目流程不能冒用模板绑定，请通过流程库预览。"));
  const int target = version ? version : versions.size() + 1;
  const auto choices = input["choices"].toObject();
  const auto goal = input["goal"].toString();
  if (goal.size() > 4096)
    return failure(QStringLiteral("目标超过 4096 字符。"));
  const auto catalog = skills::load(&error);
  if (!error.isEmpty())
    return failure(error);
  const auto directory = QJsonObject::fromVariantMap(m_directory.data());
  QHash<QString, QList<QJsonObject>> bindings;
  QHash<QString, LocalAssignmentContext> contexts;
  for (const auto &value : m_data["bindings"].toArray()) {
    const auto b = value.toObject();
    if (b["project"] != project || b["state"] != 1)
      continue;
    LocalAssignmentContext ctx;
    QString reason;
    if (!validateBinding(b, &ctx, &reason))
      continue;
    bindings[ctx.execution.memberId].append(b);
    contexts.insert(ctx.execution.memberId, ctx);
  }
  QJsonObject decisions, plans;
  // 旧版缺少技能计划时仍须提供继承候选。只读访问避免下标插入空字段。
  const auto publishedPlan = release.value("skillPlan");
  QJsonArray nodes;
  QStringList errors;
  int pending = 0;
  for (const auto &v : graph["nodes"].toArray()) {
    const auto n = v.toObject();
    if (n["kind"] != 1)
      continue;
    // 技能中心按已发布版本读取选中节点。草稿发布确认仍须完整检查所有节点。
    if (version && input.contains("node") && n["id"] != input["node"])
      continue;
    const auto id = n["id"].toString(), member = n["employee"].toString();
    auto plan =
        publishedPlan.toObject()["nodes"].toObject()[id].toObject();
    QJsonArray options, required, optional;
    if (owner.isEmpty() && publishedPlan.isUndefined()) {
      for (const auto &c :
           suggestions(project, catalog["bindings"].toObject(), versions,
                       library, directory, n, source, target)) {
        auto item = c.toObject();
        const auto k = item["key"].toString();
        const int mode = choices[k].toInt();
        if (mode < Pending || mode > Excluded)
          return failure(QStringLiteral("技能选择无效。"));
        item["mode"] = mode;
        options.append(item);
        if (mode == Pending)
          ++pending;
        else
          decisions[k] = mode;
        if (mode == Required)
          required = joined(required, {item["pin"]});
        if (mode == Optional)
          optional = joined(optional, {item["pin"]});
      }
      if (!version && (!required.isEmpty() || !optional.isEmpty())) {
        plan = {{"required", required}, {"optional", optional}};
        plans[id] = plan;
      }
    }
    QJsonObject info;
    error.clear();
    if (bindings.value(member).size() != 1)
      error = QStringLiteral(
          "当前项目需恰有一个有效任职会话，请核对授权和会话设置。");
    else {
      // 模板预览尚未挂载需求标识，沿用交付预检的验收节点判断。
      const bool verifier = delivery::cycleCheck(graph, id, !owner.isEmpty());
      const auto prompt = deliveryPrompt(goal, n, !owner.isEmpty(), false, verifier);
      info = resolveNodeSkills(
          catalog, bindings[member].first(), contexts[member],
          skills::nodeKey(project + ":" + owner, target, id), plan, prompt,
          delivery::reservePrompt(graph, id), &error);
      const auto &execution = contexts[member].execution;
      info["model"] = execution.model.modelId;
      info["adapter"] = execution.model.adapter;
      info["manual"] = n["effort"].toInt() ? 1 : 0;
      if (error.isEmpty())
        info["effort"] = nodeEffort(n, execution, roleOf(directory,n), verifier, &error);
    }
    if (!error.isEmpty())
      errors.append(n["name"].toString() + " · " + error);
    // 计数相同也可能换了执行会话，确认摘要必须包含实际任职和工作区身份。
    if (bindings.value(member).size() == 1)
      info["bindingStamp"] = digest(bindings[member].first());
    info["id"] = id;
    info["name"] = n["name"];
    info["role"] = roleOf(directory, n);
    info["candidates"] = options;
    info["error"] = error;
    nodes.append(info);
  }
  if (input.contains("node") && nodes.isEmpty())
    return failure(QStringLiteral("所选版本中没有该员工节点。"));
  if (decisions != choices)
    return failure(QStringLiteral("技能来源已变化，请重新预览。"));
  QJsonObject review{{"choices", decisions}, {"sourceVersion", source}};
  // 复核时比较图、来源、角色和摘要，避免过期窗口将确认应用到另一份图。
  review["stamp"] = digest({{"project", project},
                            {"graph", graph},
                            {"target", target},
                            {"goal", goal},
                            {"source", source},
                            {"nodes", nodes},
                            {"catalog", catalog["revision"]},
                            {"revision", saved["revision"].toInt()}});
  QJsonObject plan{
      {"sourceVersion", source}, {"nodes", plans}, {"choices", decisions}};
  return QJsonObject{{"nodes", nodes},
                     {"pending", pending},
                     {"review", review},
                     {"plan", version ? publishedPlan.toObject() : plan},
                     {"errors", QJsonArray::fromStringList(errors)},
                     {"version", target}}
      .toVariantMap();
}
} // namespace exagent::teams
