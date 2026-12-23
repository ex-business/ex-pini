#include "runtime/workflow/delivery_plan.h"
#include "plugins/team_directory/conversation/dialogue.h"
#include "configuration_defaults.h"
#include "plugins/team_directory/skills/skill_catalog.h"
#include "configuration_proposal_store.h"
#include "plugins/team_directory/employees/employee_configuration_store.h"
#include "runtime/workflow/graph_execution.h"
#include "plugins/team_directory/projects/project_routes.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/team_runtime.h"
#include "plugins/team_directory/orchestration/workflow_graph_store.h"
#include <QDir>
#include <QFileInfo>
#include <QRegularExpression>
#include <QScopeGuard>
namespace exagent::teams {
using namespace runtime_detail;
namespace {
bool fields(const QJsonObject &o, const QStringList &keys) {
  if (o.size() != keys.size())
    return false;
  for (const auto &k : keys)
    if (!o.contains(k))
      return false;
  return true;
}
QJsonObject requirementSnapshot(const QJsonObject &r) {
  auto versions = r["versions"].toArray();
  auto v = versions.isEmpty() ? QJsonObject{} : versions.last().toObject();
  v.remove("createdAt");
  return v;
}
QString shown(const QJsonValue &v) {
  if (v.isUndefined() || v.isNull())
    return QStringLiteral("—");
  if (v.isString())
    return v.toString();
  if (v.isDouble())
    return QString::number(v.toDouble());
  if (v.isBool())
    return v.toBool() ? QStringLiteral("true") : QStringLiteral("false");
  return QString::fromUtf8(
      QJsonDocument(v.isArray() ? QJsonDocument(v.toArray())
                                : QJsonDocument(QJsonObject{{"value", v}}))
          .toJson(QJsonDocument::Compact));
}
void difference(QJsonArray &rows, const QString &label,
                const QJsonValue &before, const QJsonValue &after) {
  if (before != after)
    rows.append(QJsonObject{
        {"field", label}, {"before", shown(before)}, {"after", shown(after)}});
}
} // namespace
QString TeamRuntime::configurationRequirement(const QString &session) const {
  const auto identity =
      m_host.chat.agent()->sessionExtension(session, "configuration-chat");
  return identity["kind"].toInt() == 3 ? identity["owner"].toString()
                                       : QString{};
}
QJsonObject TeamRuntime::configurationProposalPlan(const QString &session,
                                                   const QString &message,
                                                   QString *error) {
  auto identity =
      m_host.chat.agent()->sessionExtension(session, "configuration-chat");
  if (identity.isEmpty()) {
    const auto employee=m_host.chat.agent()->sessionExtension(session,"employee-chat");
    if (!employee.isEmpty()) identity={{"kind",5},{"owner",employee["member"]},{"binding",employee["binding"]}};
  }
  if (identity.isEmpty())
    return {};
  const auto *source = m_host.chat.conversationMessage(session, message, error);
  if (!source)
    return {};
  if (!source->content.contains("```pini-config"))
    return {};
  if (source->role != MessageRole::Assistant ||
      source->status != MessageStatus::Complete) {
    *error = QStringLiteral(
        "仅能预览已完成的 AI 方案，执行中或非助手消息不能应用。");
    return {};
  }
  const auto sourceText = source->content;
  if(sourceText.contains("```pini-trigger")) {
    *error=QStringLiteral("请将流程图方案与触发方案分成两条消息，分别预览确认。");return {};
  }
  if (sourceText.size() > 128000) {
    *error = QStringLiteral("方案消息过长，请分开讨论。");
    return {};
  }
  static const QRegularExpression block(
      QStringLiteral("(?:^|\\n)```pini-config[ "
                     "\\t]*\\r?\\n([\\s\\S]*?)\\r?\\n```[ \\t]*(?=\\n|$)"));
  auto matches = block.globalMatch(sourceText);
  if (!matches.hasNext()) {
    *error = QStringLiteral("方案格式不完整，请让 AI 重新生成。");
    return {};
  }
  const auto json = matches.next().captured(1);
  if (matches.hasNext()) {
    *error = QStringLiteral("每条消息只能包含一个配置方案。");
    return {};
  }
  QJsonParseError parse;
  const auto doc = QJsonDocument::fromJson(json.toUtf8(), &parse);
  const auto input = doc.object();
  const int kind = input["kind"].toInt(-1),
            revision = input["revision"].toInt(-1);
  if (parse.error != QJsonParseError::NoError || !doc.isObject() ||
      !fields(input, {"schema", "kind", "revision", "payload"}) ||
      input["schema"] != 1 || !input["kind"].isDouble() ||
      input["kind"].toDouble() != kind || kind < 1 || (kind > 5 && kind != 7 && kind != int(dialogue::Proposal::Control)) ||
      !input["revision"].isDouble() ||
      input["revision"].toDouble() != revision || revision < 0 ||
      revision >= 1000000000 || !input["payload"].isObject()) {
    *error = QStringLiteral("配置方案格式无效，未修改任何配置。");
    return {};
  }
  const auto sourceKey = digest(
      {{"session", session}, {"message", message}, {"text", sourceText}});
  const auto requirementId =
      QUuid::createUuidV5(QUuid("{880419b3-3e08-4529-bf79-4c54761001f9}"),
                          (session + ":" + message).toUtf8())
          .toString(QUuid::WithoutBraces);
  const bool promoted = kind == 4 && identity["kind"].toInt() == 3 &&
                        identity["owner"] == requirementId &&
                        !identity["originOwner"].toString().isEmpty();
  // 需求草稿中的建队或员工提案仍走团队完整校验，绝不将模型给出的 ID 当授权。
  const bool historicalTeam = kind == 1 && identity["kind"].toInt() == 3 &&
                              !identity["originOwner"].toString().isEmpty();
  const bool teamIntent = kind == 1 && (identity["kind"].toInt() == 4 || historicalTeam);
  // 项目绑定只允许本机规划会话提出，不扩大普通员工会话的可变更范围。
  const bool routeIntent = kind == 7 && configuration::planner(identity);
  const bool control = kind == int(dialogue::Proposal::Control) &&
      identity["kind"].toInt() == int(ConfigurationConversationKind::Requirement);
  if (!control && kind != identity["kind"].toInt() && !promoted && !teamIntent &&
      !routeIntent) {
    *error = QStringLiteral("方案类型与当前会话不一致。");
    return {};
  }
  m_directory.reload();
  reload();
  LocalAssignmentContext ctx, allowed;
  QJsonObject summary;
  const auto binding = find(m_data, "bindings", identity["binding"].toString());
  const auto location = m_host.chat.agent()->networkSessionIdentity(session);
  const bool setup = configuration::isSetup(identity) || configuration::planner(identity);
  // 本地组建提案只允许未关联项目的团队，确认时重新检查会话归属与模型权限。
  if (setup) {
    if (!writable() || !m_directory.error().isEmpty() ||
        !configuration::validSetup(identity, QJsonObject::fromVariantMap(m_directory.data()),
            location, m_host.chat.agent()->teamSessionSettings(session), &ctx) ||
        !configurationOwner(identity["kind"].toInt(), identity["owner"].toString(), ctx, &summary, error, true)) {
      *error = QStringLiteral("方案上下文已失效或宿主只读。");
      return {};
    }
  } else if (!writable() || !m_directory.error().isEmpty() ||
      (binding["state"] != 1 ||
       !context(binding["assignment"].toString(), binding["grant"].toString(),
                binding["workspace"].toString(), "execution.run", &ctx,
                error) ||
       identityDigest(ctx.execution) != binding["identityDigest"].toString()) ||
      location["project"] != ctx.projectId ||
      location["workspace"] != ctx.workspaceId ||
      !context(binding["assignment"].toString(), binding["grant"].toString(),
               ctx.workspaceId, "conversation.read", &allowed, error) ||
      !context(binding["assignment"].toString(), binding["grant"].toString(),
               ctx.workspaceId, "conversation.send", &allowed, error) ||
      (kind == 5 ? ctx.execution.memberId != identity["owner"].toString() : !configurationOwner(identity["kind"].toInt(),
                          identity["owner"].toString(), ctx, &summary, error,
                          true))) {
    if (error->isEmpty())
      *error = QStringLiteral("方案上下文已失效或宿主只读。");
    return {};
  }
  auto payload = input["payload"].toObject();
  if (kind==2 && fields(payload,{"deliveryPlan"})) {
    const auto generated=deliveryPlan::build(payload["deliveryPlan"].toObject(),error);
    if (generated.isEmpty()) return {};
    payload=QJsonObject{{"graph",generated}};
  }
  const auto runIntent = (kind == 3 || kind == 4)
                             ? payload.take("intent")
                             : QJsonValue(QJsonValue::Undefined);
  auto owner = identity["owner"].toString();
  if (teamIntent) {
    owner = setup ? configuration::plannerTeam(session) : ctx.execution.teamId;
    const auto data = QJsonObject::fromVariantMap(m_directory.data());
    // 只能按消息中明确的团队归属补员，切换团队后不能将旧提案套用到新团队。
    if (setup) {
      const auto selected =
          capabilityContext(ctx.projectId, {}, {}, true)["binding"]
              .toObject()["team"]
              .toString();
      if (configuration::unbound(data, selected)) {
        for (auto v : payload["operations"].toArray()) {
          auto op = v.toObject(), record = op["record"].toObject();
          if (record["teamId"] == selected ||
              (op["collection"] == "teams" && record["id"] == selected))
            owner = selected;
        }
      }
    }
    const auto team = find(data, "teams", owner);
    if (owner.isEmpty() || (team.isEmpty() && !setup) ||
        (setup && !team.isEmpty() && !configuration::unbound(data, owner))) {
      *error = QStringLiteral("方案上下文已失效或宿主只读。");
      return {};
    }
    const auto operations = payload["operations"].toArray();
    if (operations.isEmpty()) {
      *error = QStringLiteral("团队方案需要明确的变更记录。");
      return {};
    }
    summary["name"] = team.isEmpty() ? operations.first().toObject()["record"].toObject()["name"]
                                     : team["name"];
  }
  if (kind == 5) {
    const auto employee=find(QJsonObject::fromVariantMap(m_directory.data()),"members",owner);
    summary={{"name",employee["name"]}};
  }
  const auto target = routeIntent ? ctx.projectId
                      : kind == 4 ? requirementId
                                  : owner;
  QJsonObject current;
  QJsonObject library;
  if (routeIntent || !runIntent.isUndefined()) {
    library = routes::load(error);
    if (!error->isEmpty())
      return {};
  }
  if (routeIntent)
    current = routes::config(library, ctx.projectId);
  else if (kind == 5) {
    // 历史回执也含旧文本，必须在读回执和重新确认前检查本次项目授权。
    for (const auto &item : payload["memories"].toArray()) {
      if (item.toObject()["scope"] == int(memory::Scope::Project) && !ctx.readKnowledge) {
        *error = QStringLiteral("记忆归属已变化或不在当前授权范围，请重新预览。");
        return {};
      }
    }
    current=EmployeeConfigurationStore(rootPath()+"/employee-configurations").read(owner,error);
    if(current.isEmpty())return {};
  } else if (kind == 1)
    current = QJsonObject::fromVariantMap(m_directory.data());
  else if (kind == 2) {
    const auto g = workflowGraph(ctx.projectId);
    if (g.contains("error")) {
      *error = g["error"].toString();
      return {};
    }
    current = QJsonObject::fromVariantMap(g);
  } else
    current = requirementSnapshot(find(m_data, "requirements", target));
  auto receipt = proposal::readReceipt(sourceKey, error);
  if (!error->isEmpty())
    return {};
  // 后续回合执行时允许展示已应用回执，未确认的方案仍不可应用。
  // 空回执代表首次预览。以 value 读取，避免可写下标插入空字段后误入崩溃对账。
  const bool applied = receipt.value("state") == int(proposal::State::Applied);
  if (!applied && m_host.chat.agent()->activeSession(session)) {
    *error = QStringLiteral("仅能预览已完成的 AI 方案，执行中或非助手消息不能应用。");
    return {};
  }
  // 意图已落盘但尚未写入需求时，后续用户回合仍能撤销；已写入的只允许对账。
  const bool reconcileOnly = !receipt.isEmpty() && digest(current) == receipt["after"].toString();
  if (!applied && (control || (!runIntent.isUndefined() && !reconcileOnly)) &&
      !m_host.chat.currentProposalTurn(session, message)) {
    *error = QStringLiteral("方案预览已失效，请重新预览后确认。");
    return {};
  }
  // 归档后只可读取已确认的历史回执，旧草稿不能再改团队。
  if (historicalTeam && !applied) {
    *error = QStringLiteral("方案类型与当前会话不一致。");
    return {};
  }
  QJsonObject plan{
      {"session", session},  {"message", message},
      {"source", sourceKey}, {"kind", kind},
      {"owner", owner},      {"project", ctx.projectId},
      {"target", target},    {"revision", revision},
      {"payload", payload},  {"scope", summary["name"]},
      {"before", current},   {"state", int(proposal::State::Pending)},
      {"rows", QJsonArray{}}};
  // 保存方式由会话身份固定，不能由模型选择发布，历史回执沿用原方式。
  const bool flowDraft = kind == 2 && configuration::planner(identity);
  if (flowDraft) plan["draftOnly"] = true;
  if (control) {
    // 操作只来自当前需求会话；不接受模型指定项目、员工、任意命令或审批令牌。
    const auto run = find(m_data, "graphRuns", payload["run"].toString());
    const auto graph = run["graph"].toObject();
    const int operation = payload["operation"].toInt(-1);
    const auto label = dialogue::actionLabel(operation);
    if (!fields(payload, {"run","operation","updatedAt"}) || label.isEmpty() ||
        payload["operation"] != operation || run.isEmpty() || run["project"] != ctx.projectId ||
        graph["requirementId"] != owner || graph["requirementVersion"] != revision ||
        (!setup && run["team"] != ctx.execution.teamId)) {
      *error = QStringLiteral("方案上下文已失效或宿主只读。");
      return {};
    }
    plan["name"] = label;
    plan["target"] = run["id"];
    if (applied) {
      plan["state"] = int(proposal::State::Applied);
      plan["rows"] = receipt["rows"];
      plan["result"] = receipt["result"];
      return plan;
    }
    if (!receipt.isEmpty()) {
      *error = QStringLiteral("上次应用结果待核对，目标已有后续变化，已阻止重复执行。");
      return {};
    }
    if ((!setup && !validateBinding(binding, &ctx, error)) ||
        revision != current["revision"].toInt() || !payload["updatedAt"].isString() ||
        run["updatedAt"] != payload["updatedAt"] || (run["state"] != 1 && run["state"] != 2) ||
        (operation == 1 && run["state"] != 1) || (operation == 2 && run["state"] != 2)) {
      *error = QStringLiteral("执行范围已变化，请重新预览。");
      return {};
    }
    QJsonArray changes;
    difference(changes, QStringLiteral("执行批次"), QString{}, run["id"]);
    difference(changes, QStringLiteral("操作"), run["state"] == 1 ? QStringLiteral("执行中") : QStringLiteral("已暂停"), label);
    plan["rows"] = changes;
    plan["before"] = QJsonObject{{"batch", digest(run)}, {"requirement", current}};
    plan["after"] = payload;
    return plan;
  }
  if (!receipt.isEmpty()) {
    plan["receipt"] = receipt;
    plan["name"] = receipt["name"];
    plan["result"] = receipt["result"];
    plan["rows"] = receipt["rows"];
    if (receipt["state"] == 1) {
      plan["state"] = int(proposal::State::Applied);
      return plan;
    }
    // 目标已写但回执未完成时仅补记结果；目标另有变化时拒绝重放旧方案。
    if (digest(current) == receipt["after"].toString()) {
      if (!runIntent.isUndefined()) {
        auto rows = receipt["rows"].toArray();
        difference(rows, QStringLiteral("恢复核对"), QString{},
                   QStringLiteral(
                       "需求已保存，请在运行历史核对派发状态，未自动重放。"));
        plan["rows"] = rows;
        receipt["rows"] = rows;
        plan["receipt"] = receipt;
      }
      plan["reconcile"] = 1;
      return plan;
    }
    if (digest(current) != receipt["before"].toString()) {
      *error = QStringLiteral(
          "上次应用结果待核对，目标已有后续变化，已阻止重复执行。");
      return {};
    }
  }
  // 已应用/崩溃对账只依赖当前读取授权；新的写入仍要求原绑定执行器完整匹配。
  if (!setup && !validateBinding(binding, &ctx, error))
    return {};
  QJsonArray rows;
  QJsonObject after;
  if (routeIntent) {
    const auto directory = QJsonObject::fromVariantMap(m_directory.data());
    *error = routes::validate(library, directory, ctx.projectId, payload);
    if (!error->isEmpty())
      return {};
    if (current["revision"] != revision) {
      *error = QStringLiteral("绑定已更新，请重新生成方案。");
      return {};
    }
    // 上方 validate 仅接受本项目有效团队或未关联任何项目的团队。
    // 用户确认时重新生成差异并检查目录，绑定本身不创建任职或授权。
    after = payload;
    after["revision"] = revision + 1;
    const auto label = [&](const QJsonObject &c, int intent) {
      if (intent < 0) {
        auto id = c["team"].toString();
        return id.isEmpty() ? QString{}
                            : find(directory, "teams", id)["name"].toString() +
                                  " · " + id.left(8);
      }
      for (auto v : c["routes"].toArray()) {
        auto r = v.toObject();
        if (r["intent"] == intent)
          return find(library, "templates", r["id"].toString())["name"]
                     .toString() +
                 " · v" + QString::number(r["version"].toInt());
      }
      return QString{};
    };
    const QStringList labels{"项目团队", "默认流程", "缺陷修复", "代码审查",
                             "新功能"};
    for (int i = -1; i <= 3; ++i)
      difference(rows, labels[i + 1], label(current, i), label(after, i));
    plan["name"] = QStringLiteral("项目团队与流程");
  } else if (kind == 5) {
    if (current["revision"] != revision) {
      *error=QStringLiteral("员工配置版本已变化，请重新预览。"); return {};
    }
    after=employeeConfigurationChanges(ctx,current,payload,session,message,sourceKey,&rows,error);
    if(after.isEmpty())return {};
    plan["name"]=summary["name"];
  } else if (kind == 1) {
    if (!fields(payload, {"operations"}) || !payload["operations"].isArray()) {
      *error = QStringLiteral("团队方案需要明确的变更记录。");
      return {};
    }
    const auto ops = payload["operations"].toArray();
    const auto preview = m_directory.previewConversationChanges(
        owner, ops.toVariantList(), revision, teamIntent && setup);
    if (preview.contains("error")) {
      *error = preview["error"].toString();
      return {};
    }
    plan["createTeam"] = teamIntent && setup && find(current, "teams", owner).isEmpty();
    after = QJsonObject::fromVariantMap(preview["data"].toMap());
    auto *profiles = qobject_cast<accounts::Profiles *>(
        m_host.chat.agent()->accountProfiles());
    for (const auto &v : ops) {
      const auto op = v.toObject();
      const auto collection = op["collection"].toString();
      const auto record = op["record"].toObject();
      const auto old = find(current, collection, record["id"].toString());
      if (collection == "grades" && (old["model"] != record["model"] ||
                                     old["adapter"] != record["adapter"])) {
        bool configured = false;
        if (profiles)
          for (const auto &entry : profiles->rows()) {
            const auto p = entry.toMap();
            const auto type = p["kind"].toInt();
            const auto adapter = type == 1 || type == 2
                                     ? QStringLiteral("codex")
                                 : type == 3 ? QStringLiteral("openai")
                                 : type == 6 ? QStringLiteral("model_gateway")
                                             : QString{};
            if (p["enabled"].toInt() == 1 && adapter == record["adapter"] &&
                configuration::profileModel(p) == record["model"])
              configured = true;
          }
        if (!configured) {
          *error = QStringLiteral(
              "方案模型未在已启用账号中明确配置，请先配置账号与模型。");
          return {};
        }
      }
      QSet<QString> keys;
      for (auto it = old.begin(); it != old.end(); ++it)
        keys.insert(it.key());
      for (auto it = record.begin(); it != record.end(); ++it)
        keys.insert(it.key());
      auto orderedKeys = keys.values();
      orderedKeys.sort();
      for (const auto &key : orderedKeys)
        if (key != "id")
          difference(rows, record["name"].toString() + " · " + key, old[key],
                     record[key]);
    }
    plan["name"] = summary["name"];
  } else if (kind == 2) {
    const auto suggested = payload.value("skillChoices").toObject();
    // 本机规划会话仍只能存草稿。员工建议只允许携带候选键和数字选项。
    if ((!fields(payload, {"graph"}) &&
         (flowDraft || !fields(payload, {"graph","skillChoices"}) ||
          !payload.value("skillChoices").isObject())) || !payload["graph"].isObject() ||
        current["revision"].toInt() != revision) {
      *error = QStringLiteral("流程方案格式无效或版本已变化。");
      return {};
    }
    auto graph = payload["graph"].toObject();
    // 简写生成的方案必须经过标准交付校验，不能因生成器漏字段而降级成普通流程。
    if (input["payload"].toObject().contains("deliveryPlan") &&
        (graph["nodes"].toArray().isEmpty() || !graph["nodes"].toArray().first().toObject().contains("deliveryStage"))) {
      *error=QStringLiteral("标准交付阶段缺失，请重新生成计划。");
      return {};
    }
    // 未提及时沿用旧策略；显式修改按秒展示差异，边界统一由流程存储校验。
    const auto timing = current["graph"].toObject().value("approvalTiming");
    if (!graph.contains("approvalTiming") && !timing.isUndefined())
      graph["approvalTiming"] = timing;
    const auto issues = flowDraft ? orchestration::validateDraftGraph(graph)
                                  : validateWorkflowGraph(graph.toVariantMap());
    if (!issues.isEmpty()) {
      *error = issues.join('\n');
      return {};
    }
    QJsonArray nodeContext;
    QString skillError;
    const auto center = skills::load(&skillError);
    const EmployeeConfigurationStore personal(rootPath()+"/employee-configurations");
    const auto directory=QJsonObject::fromVariantMap(m_directory.data());
    const auto oldNodes=current["graph"].toObject();
    QSet<QString> readableNodes;
    QString plannedTeam, plannedWorkspace;
    // 员工节点只可引用本项目当前可用任职；发布并不启动执行或扩大任何授权。
    for (const auto &v : graph["nodes"].toArray()) {
      const auto n = v.toObject();
      if (n["kind"] != 1 || (flowDraft && n["employee"] == ""))
        continue;
      int matches=0;
      QJsonObject summary;
      const auto nodeId=n["id"].toString();
      for (const auto &v : m_data["bindings"].toArray()) {
        const auto binding=v.toObject();
        LocalAssignmentContext candidate,readable;
        QString why;
        if(binding["project"]!=ctx.projectId || binding["state"]!=1 ||
           !validateBinding(binding,&candidate,&why) ||
           candidate.execution.memberId!=n["employee"].toString())continue;
        ++matches;
        const auto &exec=candidate.execution;
        if (n.contains("deliveryStage")) {
          const auto settings=m_host.chat.agent()->teamSessionSettings(binding["session"].toString());
          const bool writes=deliveryPlan::stage(n)==deliveryPlan::Stage::Development;
          LocalAssignmentContext access;
          if (matches>1 || (!setup && exec.teamId!=ctx.execution.teamId) ||
              (!plannedTeam.isEmpty() && (plannedTeam!=exec.teamId || plannedWorkspace!=candidate.workspaceId)) ||
              settings.value("fullAccess",-1).toInt()!=0 || settings.value("write",-1).toInt()!=int(writes) ||
              !context(binding["assignment"].toString(),binding["grant"].toString(),candidate.workspaceId,
                       "conversation.read",&access,&why) ||
              !context(binding["assignment"].toString(),binding["grant"].toString(),candidate.workspaceId,
                       writes?"artifact.write":"artifact.read",&access,&why)) {
            *error=QStringLiteral("节点“%1”需要同团队同工作区的唯一有效任职，开发可写，其他岗位只读。").arg(n["name"].toString());
            return {};
          }
          plannedWorkspace=candidate.workspaceId;
          plannedTeam=exec.teamId;
        }
        // 执行授权不能代替会话读取授权。只展示同团队唯一任职，技能摘要不传给界面。
        if(matches>1 || exec.teamId!=ctx.execution.teamId ||
           !context(binding["assignment"].toString(),binding["grant"].toString(),
                    candidate.workspaceId,"conversation.read",&readable,&why))continue;
        // 新提案没有已确认的节点继承。仅展示当前默认来源，避免把候选误报为已绑定。
        QString issue = skillError;
        const auto config = issue.isEmpty()?personal.read(exec.memberId,&issue):QJsonObject{};
        const auto defaults = skills::resolve(center,exec.teamId,ctx.projectId,
            config["skills"].toArray(),freezeExecution(exec)["skills"].toArray());
        QStringList inputs,outputs;
        for(const auto &edge:graph["edges"].toArray()){
          const auto e=edge.toObject();
          if(e["to"]==nodeId)inputs<<find(graph,"nodes",e["from"].toString())["name"].toString();
          if(e["from"]==nodeId)outputs<<find(graph,"nodes",e["to"].toString())["name"].toString();
        }
        summary={{"node",n["name"]},{"member",find(directory,"members",exec.memberId)["name"]},
          {"position",find(directory,"positions",exec.positionId)["name"]},{"model",exec.model.modelId},
          {"skills",defaults.references()},{"skillsUnavailable",issue.isEmpty()?0:1},{"inputs",inputs.join(" / ")},{"outputs",outputs.join(" / ")}};
      }
      if (matches == 1 && !summary.isEmpty() &&
          find(oldNodes,"nodes",nodeId)["employee"] == n["employee"])
        readableNodes.insert(nodeId);
      if(matches>1)summary={{"node",n["name"]},{"matches",matches}};
      if(!summary.isEmpty()){
        if(n!=find(oldNodes,"nodes",nodeId))nodeContext.prepend(summary);
        else nodeContext.append(summary);
      }
      if (!matches) {
        *error =
            QStringLiteral("流程包含未在本项目就绪的员工，请先完成任职绑定。");
        return {};
      }
    }
    if (!suggested.isEmpty()) {
      // 由宿主重算候选，拒绝过期、越权及未识别的键。建议只预填，不充当确认回执。
      const auto preview = workflowSkillReview(ctx.projectId,
          {{"graph",graph.toVariantMap()},{"sourceVersion",configuration::draftSource(current)},
           {"choices",suggested.toVariantMap()}});
      if (preview.contains("error")) {
        *error = preview.value("error").toString();
        return {};
      }
      const QStringList labels{QString(),QStringLiteral("必需"),QStringLiteral("可选"),QStringLiteral("不继承")};
      QJsonObject suggestionRows;
      for (const auto &entry : preview.value("nodes").toList()) {
        const auto node = QJsonObject::fromVariantMap(entry.toMap());
        if (!readableNodes.contains(node["id"].toString())) continue;
        for (const auto &item : node["candidates"].toArray()) {
          const auto c = item.toObject();
          const int mode = c["mode"].toInt();
          if (!mode) continue;
          suggestionRows[c["key"].toString()] = rows.size();
          difference(rows,QStringLiteral("Agent 建议 · %1 · %2").arg(
              node["name"].toString(),c["pin"].toObject()["id"].toString()),
              QStringLiteral("待确认"),labels.value(mode));
        }
      }
      plan["suggestionRows"] = suggestionRows;
      if (suggestionRows.size() != suggested.size()) {
        *error = QStringLiteral("技能建议超出当前会话可读范围，请重新生成方案。");
        return {};
      }
    }
    plan["nodeContext"]=nodeContext;
    after = current;
    after["graph"] = graph;
    auto versions = current["versions"].toArray();
    // 本机助手只更新可编辑草稿，保留所有已发布版本。员工路径仍按原规则发布。
    if (!flowDraft)
      versions.append(QJsonObject{{"revision", versions.size() + 1},
                                  {"state", int(proposal::State::Applied)},
                                  {"createdAt", now()},
                                  {"graph", graph}});
    after["versions"] = versions;
    after["revision"] = revision + 1;
    if (!validStoredWorkflowGraph(after)) {
      *error = QStringLiteral("流程方案缺少有效坐标或存储字段，不能保存。");
      return {};
    }
    difference(rows, QStringLiteral("流程名称"),
               current["graph"].toObject()["name"], graph["name"]);
    const auto oldGraph = current["graph"].toObject();
    const auto nextTiming = graph.value("approvalTiming").toObject();
    difference(rows, QStringLiteral("提醒时间（秒）"),
               timing.toObject().value("remindSeconds"), nextTiming.value("remindSeconds"));
    difference(rows, QStringLiteral("升级时间（秒）"),
               timing.toObject().value("escalateSeconds"), nextTiming.value("escalateSeconds"));
    QSet<QString> nodeIds;
    for (const auto &v : oldGraph["nodes"].toArray())
      nodeIds.insert(v.toObject()["id"].toString());
    for (const auto &v : graph["nodes"].toArray())
      nodeIds.insert(v.toObject()["id"].toString());
    // 同一份草稿重启后仍按相同的节点与字段顺序展示，方便逐项复核。
    auto orderedIds = nodeIds.values();
    orderedIds.sort();
    // 首份草稿按图中节点顺序预览，避免按随机标识排序打乱步骤。
    if (flowDraft && revision == 0) {
      orderedIds.clear();
      for (const auto &node : graph["nodes"].toArray())
        orderedIds.append(node.toObject()["id"].toString());
    }
    for (const auto &id : orderedIds) {
      const auto before = find(oldGraph, "nodes", id),
                 next = find(graph, "nodes", id);
      QSet<QString> keys;
      for (auto it = before.begin(); it != before.end(); ++it)
        keys.insert(it.key());
      for (auto it = next.begin(); it != next.end(); ++it)
        keys.insert(it.key());
      auto orderedKeys = keys.values();
      orderedKeys.sort();
      for (const auto &key : orderedKeys)
        if (key != "id")
          difference(
              rows,
              (next["name"].toString(before["name"].toString()) + " · " + key),
              before[key], next[key]);
    }
    difference(rows, QStringLiteral("连线与条件"),
               current["graph"].toObject()["edges"], graph["edges"]);
    plan["name"] = graph["name"].toString();
  } else {
    if (!fields(payload, {"name", "description", "acceptance"}) ||
        !text(payload["name"], 120) || !text(payload["description"], 8192) ||
        !text(payload["acceptance"], 4096) ||
        (kind == 4 && (revision != 0 || !current.isEmpty())) ||
        (kind == 3 && current["revision"].toInt() != revision)) {
      *error = QStringLiteral("需求名称、说明、验收标准无效或版本已变化。");
      return {};
    }
    after = payload;
    after["revision"] = revision + 1;
    after["state"] = 0;
    for (const auto &key : {"name", "description", "acceptance"})
      difference(rows, QString::fromLatin1(key), current[key], payload[key]);
    difference(rows, QStringLiteral("需求状态"), current["state"], 0);
    plan["name"] = payload["name"];
    if (!runIntent.isUndefined()) {
      const int intent = runIntent.toInt(-1);
      // 已授权的需求会话可提出同团队启动请求，执行仍须桌面用户确认并核对完整路由。
      const auto config = routes::config(library, ctx.projectId);
      const bool sameTeam = kind == 3 && !ctx.execution.teamId.isEmpty() && config["team"] == ctx.execution.teamId;
      if (intent < 0 || intent > 3 || (!configuration::planner(identity) && !sameTeam)) {
        *error = QStringLiteral("仅本机项目规划会话可以提议启动绑定流程。");
        return {};
      }
      if (kind == 3) {
        for (const auto &entry : m_data["graphRuns"].toArray()) {
          const auto run = entry.toObject();
          if (run["project"] == ctx.projectId && run["graph"].toObject()["requirementId"] == owner &&
              (run["state"] == 1 || run["state"] == 2 || run["state"] == 7)) {
            *error = QStringLiteral("执行范围已变化，请重新预览。");
            return {};
          }
        }
      }
      auto route = resolveRoute(ctx.projectId, config, intent, error);
      if (!error->isEmpty())
        return {};
      auto goal = payload["name"].toString() + "\n" +
                  payload["description"].toString() + "\n验收标准：" +
                  payload["acceptance"].toString();
      if (goal.size() > 4096) {
        *error = QStringLiteral("运行目标超过4096字符，请先拆分需求。");
        return {};
      }
      route["goal"] = goal;
      route["directoryRevision"] =
          QJsonObject::fromVariantMap(m_directory.data())["revision"];
      plan["route"] = route;
      difference(rows, QStringLiteral("确认后启动"), QString{},
                 route["name"].toString() + " · v" +
                     QString::number(route["version"].toInt()));
      difference(rows, QStringLiteral("执行员工"), QString{},
                 route["assignments"]);
      difference(rows, QStringLiteral("节点与指令"), QString{}, route["steps"]);
      plan["runIntent"] = intent;
    }
  }
  if (rows.isEmpty()) {
    *error = QStringLiteral("方案没有实际变更，无需应用。");
    return {};
  }
  // 展示名称与底层键值分离；数字枚举和 UUID 保留在 raw
  // 字段，不把协议值改成文案。
  QMap<QString, QString> names, nodeNames;
  const auto addScopedNames = [&](const QJsonObject &directory) {
    for (const auto &collection : {"teams", "positions", "grades", "members"})
      for (const auto &v : directory[collection].toArray()) {
        const auto r = v.toObject();
        const auto team = QString(collection) == "teams" ? r["id"].toString()
                          : QString(collection) == "grades"
                              ? find(directory, "positions",
                                     r["positionId"].toString())["teamId"]
                                    .toString()
                              : r["teamId"].toString();
        // 名称也是受保护的数据，只解析本次授权团队内的明确引用。
        if (team == (kind == 1 ? owner : ctx.execution.teamId))
          names[r["id"].toString()] = r["name"].toString();
      }
  };
  addScopedNames(QJsonObject::fromVariantMap(m_directory.data()));
  if (kind == 1)
    addScopedNames(after);
  if (kind == 2)
    for (const auto &v : after["graph"].toObject()["nodes"].toArray()) {
      const auto n = v.toObject();
      nodeNames[n["id"].toString()] = n["name"].toString();
    }
  for (qsizetype i = 0; i < rows.size(); ++i) {
    auto row = rows[i].toObject();
    const auto field = row["field"].toString().section(" · ", -1);
    for (const auto &key : {"before", "after"}) {
      const auto value = row[key].toString();
      row[QString("raw") + key] = value;
      const bool reference = field == "teamId" || field == "positionId" ||
                             field == "gradeId" || field == "employee";
      // 普通名称与说明保持原文，不能把恰好等于 UUID 的文本解释成对象引用。
      if (reference && names.contains(value))
        row[key] = names[value] + " · " + value.left(8);
      if (field == "join" && nodeNames.contains(value))
        row[key] = nodeNames[value] + " · " + value.left(8);
      if (field == "state" || field == QStringLiteral("需求状态")) {
        const QStringList labels =
            kind == 1
                ? QStringList{QStringLiteral("草稿"), QStringLiteral("已发布"),
                              QStringLiteral("已停用")}
                : QStringList{QStringLiteral("草稿"), QStringLiteral("待审核"),
                              QStringLiteral("已确认"),
                              QStringLiteral("已验收")};
        bool ok = false;
        const int n = value.toInt(&ok);
        if (ok && n >= 0 && n < labels.size()) {
          row[key] = labels[n];
          row["enumLabels"] = 1;
        }
      }
      if (field == "kind") {
        const QStringList labels{
            QStringLiteral("数字员工"), QStringLiteral("条件分支"),
            QStringLiteral("并行"),     QStringLiteral("循环"),
            QStringLiteral("人工审批"), QStringLiteral("结束")};
        bool ok = false;
        const int n = value.toInt(&ok);
        if (ok && n >= 1 && n <= labels.size()) {
          row[key] = labels[n - 1];
          row["enumLabels"] = 1;
        }
      }
    }
    rows[i] = row;
  }
  plan["after"] = after;
  plan["rows"] = rows;
  return plan;
}
QVariantMap TeamRuntime::previewConfigurationProposal(const QString &session,
                                                      const QString &message) {
  QString error;
  const auto plan = configurationProposalPlan(session, message, &error);
  if (plan.isEmpty())
    return error.isEmpty()
               ? QVariantMap{}
               : QVariantMap{{"state", int(proposal::State::Invalid)},
                             {"error", error}};
  QVariantMap out{{"launch", plan.contains("route")},
                  {"state", plan["state"].toInt()},
                  {"scope", plan["scope"].toString()},
                  {"draftOnly", plan["draftOnly"].toBool()},
                  // 版本取自消息快照，避免把后续编辑显示成本次应用的结果。
                  {"revision", plan["revision"].toInt()},
                  {"name", plan["name"].toString()},
                  {"kind", plan["kind"].toInt()},
                  {"nodeContext",plan["nodeContext"].toArray().toVariantList()},
                  {"rows", plan["rows"].toArray().toVariantList()},
                  {"result", plan["result"].toString()}};
  if (plan["state"] != 1) {
    // 确认句柄只在本进程内有效，绑定来源消息、配置快照及短有效期，不向模型暴露写接口。
    QString token;
    for (auto it = m_configurationPreviews.begin();
         it != m_configurationPreviews.end(); ++it)
      if (it.value()["source"] == plan["source"] &&
          it.value()["before"] == plan["before"] &&
          it.value().value("route") == plan.value("route") &&
          it.value().value("nodeContext")==plan.value("nodeContext") &&
          it.value()["rows"] == plan["rows"] &&
          it.value()["expires"].toDouble() >=
              QDateTime::currentSecsSinceEpoch()) {
        token = it.key();
        break;
      }
    if (token.isEmpty()) {
      if (m_configurationPreviews.size() >= 64)
        m_configurationPreviews.clear();
      token = uuid();
      auto saved = plan;
      saved["expires"] = QDateTime::currentSecsSinceEpoch() + 600;
      m_configurationPreviews.insert(token, saved);
    }
    // 只有本机确认卡片拿到待发布图。CLI 继续只读差异，不授予模型审批能力。
    if (plan["kind"] == 2 && !plan.value("draftOnly").toBool() && plan.value("reconcile") != 1) {
      const auto before = plan["before"].toObject();
      out["skillRequest"] = QVariantMap{{"graph",plan["after"].toObject()["graph"].toObject().toVariantMap()},
          {"sourceVersion",configuration::draftSource(before)},
          {"choices",plan["payload"].toObject()["skillChoices"].toObject().toVariantMap()}};
      out["skillProject"] = plan["project"].toString();
    }
    out["token"] = token;
    out["reconcile"] = plan["reconcile"].toInt();
  }
  return out;
}
QVariantMap TeamRuntime::applyConfigurationProposal(const QString &token) {
  return applyReviewedProposal(token, {});
}
QVariantMap TeamRuntime::applyReviewedProposal(const QString &token, const QVariantMap &review) {
  auto fail = [](const QString &error) {
    // 来源消息被撤回时可能没有底层错误文本，仍必须让确认框明确显示失败。
    return QVariantMap{{"error", error.isEmpty()
                                    ? QStringLiteral("方案预览已失效，请重新预览后确认。")
                                    : error}};
  };
  if (!m_configurationPreviews.contains(token))
    return fail(QStringLiteral("方案预览已失效，请重新预览后确认。"));
  auto saved = m_configurationPreviews.value(token);
  if (saved["expires"].toDouble() < QDateTime::currentSecsSinceEpoch())
    return fail(QStringLiteral("方案预览已过期，请重新预览后确认。"));
  QString error;
  auto plan = configurationProposalPlan(saved["session"].toString(),
                                        saved["message"].toString(), &error);
  if (plan.isEmpty())
    return fail(error);
  if (plan["source"] != saved["source"] ||
      (plan["state"] != 1 && plan["reconcile"] != 1 &&
       plan["before"] != saved["before"]))
    return fail(QStringLiteral("预览后配置已变化，请重新查看差异。"));
  // 其他入口已完成确认时只消费旧令牌，避免重写回执或再次升级会话。
  if (plan["state"] == int(proposal::State::Applied)) {
    m_configurationPreviews.remove(token);
    return {{"state", int(proposal::State::Applied)}, {"result", plan["result"].toString()},
            {"kind", plan["kind"].toInt()}};
  }
  if (plan["reconcile"] != 1 &&
      (plan.value("nodeContext")!=saved.value("nodeContext") ||
       plan.value("route") != saved.value("route") ||
       (plan["kind"] == 7 && plan["rows"] != saved["rows"])))
    return fail(QStringLiteral("执行范围已变化，请重新预览。"));
  if (plan["kind"] == 5 && plan["reconcile"] != 1
      && plan["after"].toObject()["skills"] != saved["after"].toObject()["skills"])
    return fail(QStringLiteral("预览后技能内容已变化，请重新查看差异。"));
  const auto key = plan["source"].toString();
  if (!QDir().mkpath(QFileInfo(proposal::receiptPath(key)).absolutePath()))
    return fail(QStringLiteral("方案记录目录不可写。"));
  QLockFile lock(proposal::receiptPath(key) + ".lock");
  if (!lock.tryLock(0))
    return fail(QStringLiteral("方案正在应用，请稍后核对结果。"));
  auto receipt = plan["receipt"].toObject();
  const auto kind = plan["kind"].toInt();
  const auto target = plan["target"].toString();
  if (plan["state"] != 1 && plan["reconcile"] != 1) {
    // 预览冻结的 after 含版本时间；不能在确认时重新生成另一份发布快照。
    plan["after"] = saved["after"];
    // 回执、保存和崩溃对账必须使用同一份最终快照。继承选择只能来自本机确认窗口。
    if (kind == 2 && !plan.value("draftOnly").toBool()) {
      auto after = plan["after"].toObject();
      auto versions = after["versions"].toArray();
      if (versions.isEmpty() || review.isEmpty())
        return fail(QStringLiteral("请先核对节点技能并确认发布。"));
      const auto checked = workflowSkillReview(plan["project"].toString(),
          {{"graph",after["graph"].toObject().toVariantMap()},
           {"sourceVersion",configuration::draftSource(plan["before"].toObject())},
           {"choices",review.value("choices").toMap()}});
      if (checked.contains("error")) return fail(checked["error"].toString());
      if (!checked["errors"].toList().isEmpty() || checked["pending"].toInt() ||
          QJsonObject::fromVariantMap(checked["review"].toMap()) != QJsonObject::fromVariantMap(review))
        return fail(QStringLiteral("技能或执行范围已变化，请重新核对后发布。"));
      // 历史回执同时保留原建议和人工最终决定，不能将改选前的建议显示为发布结果。
      auto rows = plan["rows"].toArray();
      const auto indexes = plan.value("suggestionRows").toObject();
      const auto choices = checked["review"].toMap().value("choices").toMap();
      const QStringList labels{QString(),QStringLiteral("必需"),QStringLiteral("可选"),QStringLiteral("不继承")};
      for (auto it = indexes.begin(); it != indexes.end(); ++it) {
        const int index = it.value().toInt();
        auto row = rows.at(index).toObject();
        row["field"] = QStringLiteral("最终确认 · ") + row["field"].toString().section(QStringLiteral(" · "),1);
        row["before"] = QStringLiteral("建议") + row["after"].toString();
        row["rawbefore"] = row.value("before");
        row["after"] = labels.value(choices.value(it.key()).toInt());
        row["rawafter"] = row.value("after");
        rows[index] = row;
      }
      plan["rows"] = rows;
      auto release = versions.last().toObject();
      release["skillPlan"] = QJsonObject::fromVariantMap(checked["plan"].toMap());
      versions[versions.size()-1] = release;
      after["versions"] = versions;
      after["draftSource"] = versions.size();
      plan["after"] = after;
    }
    receipt = {{"source", key},
               {"state", int(proposal::State::Pending)},
               {"before", digest(plan["before"].toObject())},
               {"after", digest(plan["after"].toObject())},
               {"result", target},
               {"name", plan["name"]},
               {"at", now()},
               {"rows", plan["rows"]}};
    if (!proposal::writeReceipt(key, receipt, &error))
      return fail(error);
    bool ok = false;
    if (kind == int(dialogue::Proposal::Control)) {
      // 在写锁内最后核对目标，取消时只停止已标记取消的任务。
      const auto operation = plan["payload"].toObject()["operation"].toInt();
      ok = commit([&](QJsonObject &root, QString *reason) {
        const auto before = plan["before"].toObject();
        if (digest(find(root,"graphRuns",target)) != before["batch"] ||
            requirementSnapshot(find(root,"requirements",plan["owner"].toString())) != before["requirement"].toObject()) {
          *reason = QStringLiteral("执行范围已变化，请重新预览。");
          return false;
        }
        return applyWorkflowGraphAction(root, target, operation, {}, reason);
      });
      if (ok && operation == int(dialogue::Action::Cancel)) stopCancelledWorkflows();
    } else if (kind == 7) {
      error = bindProjectRoutes(target, plan["revision"].toInt(),
                                plan["payload"].toObject().toVariantMap());
      if (!error.isEmpty())
        return fail(error);
      ok = true;
    } else if (kind == 5) {
      ok=EmployeeConfigurationStore(rootPath()+"/employee-configurations").save(target,
          plan["revision"].toInt(),plan["after"].toObject(),&m_error);
    } else if (kind == 1)
      ok = m_directory.applyConversationChanges(
          plan["owner"].toString(),
          plan["payload"].toObject()["operations"].toArray().toVariantList(),
          plan["revision"].toInt(), plan["createTeam"].toBool());
    else if (kind == 2) {
      auto record = plan["after"].toObject().toVariantMap();
      if (!plan.value("draftOnly").toBool()) record["skillReview"] = review;
      ok = saveWorkflowGraph(plan["project"].toString(),record,plan["revision"].toInt());
    } else {
      auto record = plan["payload"].toObject();
      record["id"] = target;
      record["project"] = plan["project"];
      record["revision"] = plan["revision"];
      record["state"] = 0;
      ok = !saveRequirement(record.toVariantMap()).isEmpty();
    }
    if (!ok)
      return fail(kind == 1 ? m_directory.error() : m_error);
  }
  // 新需求继续使用原对话；若关联保存失败，保留意图记录，下次只补齐归属而不重复建需求。
  if (kind == 4 &&
      !m_host.chat.promoteRequirementConversation(
          plan["session"].toString(), target, plan["name"].toString(), &error))
    return fail(error);
  // 需求已保存后才启动；崩溃对账只补回执，不重放可能已经产生外部影响的任务。
  QString launchError;
  if ((kind == 3 || kind == 4) && plan.value("route").isObject() && plan.value("reconcile") != 1) {
    const auto project = plan["project"].toString();
    const auto intent = plan["runIntent"].toInt();
    auto actual = requirementRoute(project, target, intent);
    auto expected = plan["route"].toObject();
    auto graph = expected["graph"].toObject();
    graph["requirementId"] = target;
    graph["requirementVersion"] = plan["revision"].toInt() + 1;
    expected["graph"] = graph;
    auto stamp = actual.take("stamp").toString();
    if (QJsonObject::fromVariantMap(actual) != expected)
      launchError = QStringLiteral("执行配置变化，请从需求重新预览。");
    else
      launchError = runRequirementRoute(project, target, intent, stamp);
    auto rows = receipt["rows"].toArray();
    difference(rows, QStringLiteral("启动结果"), QString{},
               launchError.isEmpty() ? QStringLiteral("已启动") : launchError);
    receipt["rows"] = rows;
  }
  receipt["state"] = int(proposal::State::Applied);
  if (!proposal::writeReceipt(key, receipt, &error))
    return fail(error);
  m_configurationPreviews.remove(token);
  emit changed();
  if (!launchError.isEmpty())
    return fail(QStringLiteral("需求已保存，流程未启动。") + launchError);
  return {{"state", int(proposal::State::Applied)},
          {"result", target},
          {"kind", kind}};
}
} // namespace exagent::teams
