#include "plugins/team_directory/projects/manager_binding.h"
#include "plugins/team_directory/orchestration/delivery/web_capabilities.h"
#include "runtime/workflow/delivery_plan.h"
#include "plugins/team_directory/orchestration/requirements/project_requirement.h"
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
#include <algorithm>
namespace exagent::teams {
using namespace runtime_detail;
namespace {
// 图片仅用于定位原始需求。当前消息仍须属于最后一轮，澄清和绑定回合不能挤掉来源图片。
struct IntakeSource {
  QString image;
  QString turn;
};
IntakeSource intakeSource(ChatController &chat, const QString &session, const QString &message) {
  IntakeSource source;
  if (chat.currentSessionId() != session || !chat.currentProposalTurn(session, message)) return source;
  const auto &messages = chat.messages()->messages();
  for (auto it = messages.crbegin(); it != messages.crend(); ++it) {
    if (it->role != MessageRole::User) continue;
    if (source.turn.isEmpty()) source.turn = it->id;
    if (!it->attachments.isEmpty()) {
      if (it->status == MessageStatus::Complete) source.image = it->id;
      break;
    }
  }
  return source;
}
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
                                                   QString *error,bool exchange) {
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
      input["kind"].toDouble() != kind || kind < 1 || (kind > 5 && kind != 7 && kind != int(dialogue::Proposal::Control) && kind != int(dialogue::Proposal::Delivery)) ||
      !input["revision"].isDouble() ||
      input["revision"].toDouble() != revision || revision < 0 ||
      revision >= 1000000000 || !input["payload"].isObject()) {
    *error = QStringLiteral("配置方案格式无效，未修改任何配置。");
    return {};
  }
  const auto sourceKey = digest(
      {{"session", session}, {"message", message}, {"text", sourceText}});
  if (kind == int(dialogue::Proposal::Delivery))
    return draftDeliveryPlan(session,message,sourceKey,identity,revision,input["payload"].toObject(),error,exchange);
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
  // 需求讨论中改口后，上一轮推荐不能继续写入绑定；已落盘的旧回执仍可核对。
  const bool bindingSuggestion = routeIntent && identity["kind"].toInt() != int(ConfigurationConversationKind::Workflow);
  if (!applied && (control || ((bindingSuggestion || !runIntent.isUndefined()) && !reconcileOnly)) &&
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
      if (bindingSuggestion && receipt.contains("draftContinuation")) {
        const auto draft = receipt["draftContinuation"].toObject();
        plan["continuationState"] = draft["state"];
        if (draft["state"] == int(proposal::DraftContinuation::Prepared) &&
            receipt["result"] == target && digest(current) == receipt["after"].toString()) {
          const auto source = intakeSource(m_host.chat, session, message);
          if (draft["turn"] == source.turn && draft["image"] == source.image)
            plan["canResumeDraft"] = true;
        }
      }
      return plan;
    }
    // 目标已写但回执未完成时仅补记结果；目标另有变化时拒绝重放旧方案。
    if (digest(current) == receipt["after"].toString()) {
      // 本机确认的网页交付不要求模型写入 intent，恢复时也必须明确提示核对，不能重派。
      const auto recorded = receipt["rows"].toArray();
      const bool requestedLaunch = std::any_of(recorded.cbegin(), recorded.cend(), [](const QJsonValue &row) {
        const auto field = row.toObject()["field"].toString();
        return field == QStringLiteral("本地交付") || field == QStringLiteral("确认后启动");
      });
      if (requestedLaunch) {
        auto rows = recorded;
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
    // 绑定只保存引用。展示实际岗位缺口，不能因保存成功就承诺可启动。
    if (bindingSuggestion && !payload["routes"].toArray().isEmpty()) {
      QString issue;
      resolveRoute(ctx.projectId, after, routes::Default, &issue);
      if (!issue.isEmpty()) plan["defaultRouteIssue"] = issue;
      // 只在首次补齐默认流程时提供续接，常规换队或升级版本仍只修改绑定。
      if (current["routes"].toArray().isEmpty()) {
        const auto source = intakeSource(m_host.chat, session, message);
        if (!source.image.isEmpty()) {
          plan["imageSource"] = source.image;
          plan["intakeTurn"] = source.turn;
          // 非本轮附图时不默认沿用旧主题。用户仍可明确选择按最新讨论继续，不再要求重传图片。
          plan["draftAfterBinding"] = source.turn == source.image ? 1 : 2;
        }
      }
    }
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
    if (kind == 3 && !runIntent.isUndefined()) {
      for (const auto &entry : m_data["graphRuns"].toArray()) {
        const auto run = entry.toObject();
        if (run["project"] == ctx.projectId && run["graph"].toObject()["requirementId"] == owner &&
            (run["state"] == 1 || run["state"] == 2 || run["state"] == 7)) {
          *error = QStringLiteral("执行范围已变化，请重新预览。");
          return {};
        }
      }
    }
    // 按实际选中的模板核对，专项意图回退到默认网页流程也必须逐批确认。
    bool browserRoute = false;
    const int proposed = runIntent.isUndefined() ? int(routes::Default) : runIntent.toInt(-1);
    // 原规划会话选择仅存稿后，显式提出启动仍按新需求版本单独确认，不复用首版目录。
    const bool promotedPlan = kind == 3 && identity["originOwner"] == ctx.projectId && !runIntent.isUndefined();
    if ((kind == 4 || promotedPlan) && configuration::planner(identity) &&
        proposed >= routes::Default && proposed <= routes::Feature) {
      const auto source = intakeSource(m_host.chat, session, message);
      if (!source.image.isEmpty() || !runIntent.isUndefined()) {
        QString issue;
        const auto store = runIntent.isUndefined() ? routes::load(&issue) : library;
        const auto config = routes::config(store, ctx.projectId);
        const auto ref = routes::selectedRoute(config, proposed);
        if (!ref.isEmpty()) {
          const auto graph = routes::version(store, ref["id"].toString(), ref["version"].toInt())["graph"].toObject();
          for (const auto &node : graph["nodes"].toArray())
            if (node.toObject()["deliveryMode"] == int(deliveryPlan::Mode::Browser)) browserRoute = true;
        }
        if (browserRoute && promotedPlan && current["state"] != int(orchestration::RequirementState::Draft)) {
          // 已确认版本可能已创建批次。禁止把历史目录附加到新交付，也不能自动重放未知结果。
          *error = QStringLiteral("请先核对该版本的运行记录。重新交付须先保存不含旧交付目录的新草稿，再确认启动。");
          return {};
        }
        if (browserRoute && ref["intent"] != int(routes::Default)) {
          issue = QStringLiteral("本地网页交付只支持项目默认流程。请先核对默认流程，或仅保存草稿。");
        } else if (browserRoute && source.turn.isEmpty()) {
          issue = QStringLiteral("请回到项目规划会话，重新预览本批交付。");
        } else if (browserRoute) {
          // 同时冻结原图和当前提案的用户消息，防止切换会话、清除附件后旧预览仍可启动。
          auto route = resolveRoute(ctx.projectId, config, routes::Default, &issue);
          const auto workspace = routes::browserWorkspace(route["graph"].toObject());
          const auto folder = "delivery-" + routes::runKey(ctx.projectId, target, revision + 1);
          const auto option = webOption(payload, folder, workspace, route["graph"].toObject(), target, issue);
          if (issue.isEmpty()) {
            route["goal"] = option["goal"];
            route["directoryRevision"] = QJsonObject::fromVariantMap(m_directory.data())["revision"];
            plan["browserOption"] = QJsonObject{{"route", route}, {"workspace", workspace}, {"boundary", option["boundary"]},
                                                {"image", source.image}, {"turn", source.turn}, {"criteria", option["criteria"]}};
          }
        } else if (issue.isEmpty() && config["routes"].toArray().isEmpty())
          issue = QStringLiteral("请先为项目绑定默认流程。");
        if (!issue.isEmpty()) plan["defaultRouteIssue"] = issue;
      }
    }
    if (!browserRoute && !runIntent.isUndefined()) {
      const int intent = runIntent.toInt(-1);
      // 已授权的需求会话可提出同团队启动请求，执行仍须桌面用户确认并核对完整路由。
      const auto config = routes::config(library, ctx.projectId);
      const bool sameTeam = kind == 3 && !ctx.execution.teamId.isEmpty() && config["team"] == ctx.execution.teamId;
      if (intent < 0 || intent > 3 || (!configuration::planner(identity) && !sameTeam)) {
        *error = QStringLiteral("仅本机项目规划会话可以提议启动绑定流程。");
        return {};
      }
      auto route = resolveRoute(ctx.projectId, config, intent, error);
      if (!error->isEmpty())
        return {};
      // 任职会话仍保留原保存权限，但网页批授权只由本机规划会话或已保存需求发起。
      const auto nodes = route["graph"].toObject()["nodes"].toArray();
      if (std::any_of(nodes.cbegin(), nodes.cend(), [](const auto &value) {
            return value.toObject()["deliveryMode"] == int(deliveryPlan::Mode::Browser);
          })) {
        plan["defaultRouteIssue"] = QStringLiteral("请先保存草稿，再从需求的“按流程执行”确认本批交接与离线取证。");
      } else {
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
  }
  // 已存草稿可以原文启动，预览真实状态差异。禁止让普通“保存”入口制造内容相同的空修订。
  if (rows.isEmpty() && plan.contains("browserOption")) {
    plan["launchOnly"] = 1;
    difference(rows, QStringLiteral("需求状态"), int(orchestration::RequirementState::Draft),
               int(orchestration::RequirementState::Confirmed));
  }
  if (rows.isEmpty()) {
    *error = plan.value("defaultRouteIssue").toString(QStringLiteral("方案没有实际变更，无需应用。"));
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
// 令牌只绑定本机宿主计算的差异，模型无法直接携带源项目、任职或经验引用。
static QJsonObject visibleExchange(const QJsonObject &plan) {
  if (plan["state"]!=0 || !plan.contains("exchangeMode")) return {};
  QJsonObject option{{"mode",plan["exchangeMode"]},{"label",plan["exchangeLabel"]},
                     {"detail",plan["exchangeDetail"]},{"rows",plan["rows"]},
                     {"browserSummary",plan["permissions"]}};
  // 将备选经理与当次复用范围一起展示、核对，禁止套用默认团队的经理。
  const auto owner=manager::option(plan);
  if (!owner.isEmpty()) option["manager"]=owner;
  option["digest"]=digest({{"visible",option},{"source",plan["source"]},{"scope",plan["before"]}});
  return option;
}
QVariantMap TeamRuntime::previewConfigurationProposal(const QString &session,
                                                      const QString &message) {
  QString error;
  auto plan = configurationProposalPlan(session, message, &error);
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
  if (plan["kind"] == int(dialogue::Proposal::Delivery) && plan["state"] == 0) {
    if (plan.value("initial")==1 && plan.value("recovering")!=1 && m_host.chat.currentSessionId()==session) {
      QString reason;
      const auto alternative=configurationProposalPlan(session,message,&reason,true);
      const auto option=visibleExchange(alternative);
      // 空白项目没有接管字段。用只读访问避免把缺失项写成 null，导致两份同范围预览无法匹配。
      if (!option.isEmpty() && alternative["source"]==plan["source"] &&
          alternative.value("takeover")==plan.value("takeover")) {
        plan["exchangeOption"]=option;
        out["exchange"]=option.toVariantMap();
      }
    }
    const auto candidate=manager::option(plan);
    if (!candidate.isEmpty()) out["manager"]=candidate.toVariantMap();
    out["takeover"]=plan.value("takeover").toInt();
    out["recovering"]=plan["recovering"].toInt();
    out["browserSummary"] = plan["permissions"].toString();
    out["launchOnly"] = 1;
  }
  if (plan.contains("browserOption")) {
    const auto option = plan["browserOption"].toObject();
    const auto route = option["route"].toObject();
    out["browserSummary"] = route["name"].toString() + " · v" + QString::number(route["version"].toInt()) +
        "\n" + route["assignments"].toString() + "\n" + option["boundary"].toString() +
        "\n" + delivery::web::capabilitySummary();
    out["browserSteps"] = route["steps"].toString();
    out["launchOnly"] = plan.value("launchOnly").toInt();
    if (option["criteria"] != plan["payload"].toObject()["acceptance"])
      out["browserSummary"] = out["browserSummary"].toString() +
          QStringLiteral("\n启动时补充以下验收编号，原文保留。仅存草稿不补号。\n") + option["criteria"].toString();
  }
  if (plan.contains("draftAfterBinding"))
    out["draftAfterBinding"] = plan["draftAfterBinding"].toInt();
  if (plan.contains("defaultRouteIssue"))
    out["defaultRouteIssue"] = plan["defaultRouteIssue"].toString();
  if (plan.contains("continuationState")) {
    out["continuationState"] = plan["continuationState"].toInt();
    out["canResumeDraft"] = plan["canResumeDraft"].toBool();
  }
  if (plan["state"] != 1 || plan["canResumeDraft"].toBool()) {
    // 确认句柄只在本进程内有效，绑定来源消息、配置快照及短有效期，不向模型暴露写接口。
    QString token;
    for (auto it = m_configurationPreviews.begin();
         it != m_configurationPreviews.end(); ++it)
      if (it.value()["source"] == plan["source"] &&
          it.value()["before"] == plan["before"] &&
          it.value().value("browserOption") == plan.value("browserOption") &&
          it.value().value("exchangeOption") == plan.value("exchangeOption") &&
          it.value().value("draftAfterBinding") == plan.value("draftAfterBinding") &&
          it.value().value("imageSource") == plan.value("imageSource") &&
          it.value().value("intakeTurn") == plan.value("intakeTurn") &&
          it.value().value("canResumeDraft") == plan.value("canResumeDraft") &&
          it.value().value("receipt") == plan.value("receipt") &&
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
  // 编排消息本身不授权。只消费明确确认离线取证的一次性令牌。
  if (plan["kind"] == int(dialogue::Proposal::Delivery)) {
    // 已有工作区必须另行确认，旧客户端的普通交付确认不能扩大授权。
    const bool takeover=plan.value("takeover")==1;
    const bool exchange=review.contains("exchange");
    const bool managed=review.contains("manager");
    if (review.size()!=(takeover ? 2 : 1)+int(exchange)+3*int(managed) || (takeover && review.value("takeover")!=1) ||
        saved.value("takeover")!=plan.value("takeover") || review.value("localWeb")!=1 || plan["state"]!=0 ||
        saved["permissions"]!=plan["permissions"] || saved["rows"]!=plan["rows"])
      return fail(QStringLiteral("本批授权不完整或已确认，请核对执行记录。"));
    if (exchange) {
      const auto option=saved["exchangeOption"].toObject();
      plan=configurationProposalPlan(saved["session"].toString(),saved["message"].toString(),&error,true);
      if (option.isEmpty() || review.value("exchange").toString()!=option["digest"].toString() ||
          visibleExchange(plan)!=option || plan["source"]!=saved["source"] || plan.value("takeover")!=saved.value("takeover"))
        return fail(QStringLiteral("经验来源、员工或权限已变化，请核对最新方案。"));
    }
    if (managed) {
      const auto candidate=manager::option(plan);
      if (candidate.isEmpty() || candidate.contains("error") || candidate!=(exchange?saved["exchangeOption"].toObject()["manager"].toObject():manager::option(saved)) ||
          review.value("manager").toString()!=candidate["digest"].toString())
        return fail(QStringLiteral("经理、岗位或授权范围已变化，请重新预览。"));
      // 规则原文和用户预览摘要必须一致，未知条款不能回退为普通交付。
      const auto rules=manager::compileRules(review.value("rules").toString());
      if (rules.contains("error") || rules["digest"]!=review.value("rulesDigest").toString())
        return fail(QStringLiteral("统筹规则有变化，请重新核对。"));
      auto prepared=plan["prepared"].toObject();
      auto owner=candidate;
      owner["rules"]=rules;
      prepared["manager"]=owner;
      plan["prepared"]=prepared;
    }
    m_configurationPreviews.remove(token);
    if (plan["initial"]==1) {
      // 首次交付先固化用户看到的需求，再提升原会话；中断后只允许同一消息续接。
      const auto target=plan["target"].toString();
      const auto project=plan["project"].toString();
      if (m_host.chat.currentProjectId()!=project || m_host.chat.currentSessionId()!=plan["session"].toString() ||
          saved["draft"]!=plan["draft"] || saved["target"]!=target)
        return fail(QStringLiteral("当前项目或需求已变化，请重新核对。"));
      auto record=plan["draft"].toObject();
      if (find(m_data,"requirements",target).isEmpty()) {
        record["id"]=target;
        record["project"]=project;
        record["revision"]=0;
        if (saveRequirement(record.toVariantMap()).isEmpty()) return fail(m_error);
      }
      if (!m_host.chat.promoteRequirementConversation(plan["session"].toString(),target,record["name"].toString(),&error))
        return fail(error);
      const auto verified=configurationProposalPlan(plan["session"].toString(),plan["message"].toString(),&error,exchange);
      if (verified.isEmpty() || verified["before"]!=plan["before"] || verified["state"]!=0 ||
          verified["permissions"]!=plan["permissions"] || verified["source"]!=plan["source"])
        return fail(QStringLiteral("需求已保存，编排范围需重新核对。")+error);
    }
    auto launched=startPreparedDelivery(plan["prepared"].toObject());
    if (launched.value("id").toString().isEmpty()) return fail(launched.value("error").toString());
    launched["state"]=int(proposal::State::Applied);
    return launched;
  }
  const bool resumeDraft = review.value("resumeDraft").toInt() == 1;
  if (resumeDraft && (review.size() != 1 || plan["kind"] != 7 ||
                      !saved.value("canResumeDraft").toBool() || !plan.value("canResumeDraft").toBool() ||
                      saved.value("receipt") != plan.value("receipt")))
    return fail(QStringLiteral("续接范围已变化，请核对原会话和绑定。未重发。"));
  // 其他入口已完成确认时只消费旧令牌，避免重写回执或再次升级会话。
  if (!resumeDraft && plan["state"] == int(proposal::State::Applied)) {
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
  // 是否继续由本机确认框决定。模型负载、CLI 预览和重复回执均不能触发新回合。
  const bool draftAfterBinding = plan["kind"] == 7 && review.value("draftAfterBinding").toInt() == 1;
  if (draftAfterBinding && (!saved.contains("draftAfterBinding") ||
                            saved.value("draftAfterBinding") != plan.value("draftAfterBinding") ||
                            saved.value("imageSource") != plan.value("imageSource") ||
                            saved.value("intakeTurn") != plan.value("intakeTurn") ||
                            plan.value("reconcile") == 1))
    return fail(QStringLiteral("方案预览已失效，请重新预览后确认。"));
  const bool browser = review.value("localWeb").toInt() == 1;
  if (!browser && plan.value("launchOnly") == 1)
    return fail(QStringLiteral("需求草稿未变化。启动本地交付需要单独确认。"));
  if (browser && (!plan.contains("browserOption") || saved.value("browserOption") != plan.value("browserOption") ||
                  plan.value("reconcile") == 1 || m_host.chat.currentProjectId() != plan["project"].toString()))
    return fail(QStringLiteral("执行范围已变化，请重新预览。"));
  const auto key = plan["source"].toString();
  if (!QDir().mkpath(QFileInfo(proposal::receiptPath(key)).absolutePath()))
    return fail(QStringLiteral("方案记录目录不可写。"));
  QLockFile lock(proposal::receiptPath(key) + ".lock");
  if (!lock.tryLock(0))
    return fail(QStringLiteral("方案正在应用，请稍后核对结果。"));
  auto receipt = plan["receipt"].toObject();
  // 绑定方案计算和加锁之间，另一入口可能已落盘。不能回写较早的续接状态。
  if (plan["kind"] == 7) {
    const auto locked = proposal::readReceipt(key, &error);
    if (!error.isEmpty()) return fail(error);
    if (locked != receipt)
      return fail(QStringLiteral("绑定记录已更新，请重新核对。未重复执行。"));
  }
  const auto kind = plan["kind"].toInt();
  const auto target = plan["target"].toString();
  // 绑定与续接共享方案锁。恢复仅允许明确未发且原图、用户回合、项目绑定均未变化的记录。
  auto continueDraft = [&]() -> QString {
    auto draft = receipt.value("draftContinuation").toObject();
    auto &chat = m_host.chat;
    const auto session = plan["session"].toString();
    const auto source = intakeSource(chat, session, plan["message"].toString());
    const auto binding = routes::config(routes::load(&error), target);
    if (!error.isEmpty() || receipt["state"] != int(proposal::State::Applied) ||
        receipt["result"] != target || digest(binding) != receipt["after"].toString() ||
        draft["state"] != int(proposal::DraftContinuation::Prepared) ||
        source.image.isEmpty() || source.turn.isEmpty() ||
        draft["image"] != source.image || draft["turn"] != source.turn ||
        chat.currentProjectId() != target || chat.previewMode())
      return QStringLiteral("绑定已保存。原会话、附图或绑定已变化，未续接，请按最新需求继续。");
    if (!chat.draft().isEmpty() || !chat.designSelection().isEmpty() || chat.designCaptureBusy() ||
        chat.agent()->activeSession(session) || chat.agent()->authenticating() ||
        !chat.agent()->approval().isEmpty() || !chat.agent()->followUps().isEmpty())
      return QStringLiteral("绑定已保存，草稿整理尚未发送。请先处理当前输入、审批或排队消息，再从绑定回执继续。");
    // 调用提交前先写入待核对。中断或未收到回合号均不可据此猜测发送失败。
    draft["state"] = int(proposal::DraftContinuation::Checking);
    receipt["draftContinuation"] = draft;
    if (!proposal::writeReceipt(key, receipt, &error))
      return QStringLiteral("绑定已保存，续接未发送。") + error;
    const auto next = QStringLiteral("项目绑定已确认。以本轮最终讨论的目标为准，按最新绑定直接给出需求草稿和逐条验收标准，"
                                     "仅当该目标引用图片时沿用图片分析，保留画面中的具体数值与状态，不补造规则。只输出草稿预览，不加 intent、不启动。");
    const auto run = chat.agent()->submitIndependent(session, next, AgentController::InputOrigin::IntakeContinuation);
    if (run.isEmpty())
      return QStringLiteral("绑定已保存，续接结果待核对。请先查看原会话和运行记录，未自动重发。");
    draft["state"] = int(proposal::DraftContinuation::Submitted);
    draft["run"] = run;
    receipt["draftContinuation"] = draft;
    if (!proposal::writeReceipt(key, receipt, &error))
      return QStringLiteral("绑定已保存，续接已提交但回执保存失败。请核对原会话，勿重发。");
    emit changed();
    return {};
  };
  if (resumeDraft) {
    m_configurationPreviews.remove(token);
    const auto issue = continueDraft();
    if (!issue.isEmpty()) return fail(issue);
    return {{"state", int(proposal::State::Applied)}, {"result", target}, {"kind", kind}};
  }
  if (plan["state"] != 1 && plan["reconcile"] != 1) {
    // 预览冻结的 after 含版本时间；不能在确认时重新生成另一份发布快照。
    plan["after"] = saved["after"];
    if (browser) {
      // 只有桌面明确选择交付后才把目录边界写入需求。回执与实际保存的版本须完全一致。
      const auto option = plan["browserOption"].toObject();
      auto content = plan["payload"].toObject();
      content["description"] = content["description"].toString() + "\n" + option["boundary"].toString();
      content["acceptance"] = option["criteria"];
      plan["payload"] = content;
      content["revision"] = plan["revision"].toInt() + 1;
      content["state"] = int(orchestration::RequirementState::Confirmed);
      plan["after"] = content;
      plan["route"] = option["route"];
      plan["runIntent"] = int(routes::Default);
      auto rows = plan["rows"].toArray();
      // 本地交付可改变草稿未变化的字段，回执仍须反映实际入账的正文和状态。
      for (const auto &key : {"description", "acceptance"}) {
        bool found = false;
        for (qsizetype i = 0; i < rows.size(); ++i) {
          auto row = rows[i].toObject();
          if (row["field"] != key) continue;
          row["after"] = content[key];
          row["rawafter"] = content[key];
          rows[i] = row;
          found = true;
          break;
        }
        if (!found) difference(rows, QString::fromLatin1(key), plan["before"].toObject()[key], content[key]);
      }
      for (qsizetype i = rows.size(); i > 0; --i)
        if (rows.at(i-1).toObject()["field"] == QStringLiteral("需求状态")) rows.removeAt(i-1);
      const auto previous = plan["before"].toObject();
      rows.append(QJsonObject{{"field",QStringLiteral("需求状态")},
                               {"before",previous.isEmpty() ? QStringLiteral("—") : QStringLiteral("草稿")},
                               {"after",QStringLiteral("已确认")},{"enumLabels",1},
                               {"rawbefore",shown(previous["state"])},{"rawafter",shown(content["state"])}});
      difference(rows, QStringLiteral("本地交付"), QString{}, plan["route"].toObject()["name"]);
      plan["rows"] = rows;
    }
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
    // 先记录用户选择，再写绑定。崩溃对账仅补回执，明确未发的续接需在原卡片重新确认。
    if (draftAfterBinding)
      receipt["draftContinuation"] = QJsonObject{{"state", int(proposal::DraftContinuation::Prepared)},
                                                  {"turn", plan.value("intakeTurn")},
                                                  {"image", plan.value("imageSource")}};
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
      record["state"] = plan["after"].toObject()["state"];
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
    auto actual = buildRequirementRoute(project, target, intent, false);
    auto expected = plan["route"].toObject();
    auto graph = expected["graph"].toObject();
    graph["requirementId"] = target;
    graph["requirementVersion"] = plan["revision"].toInt() + 1;
    expected["graph"] = graph;
    auto stamp = actual.take("stamp").toString();
    if (QJsonObject::fromVariantMap(actual) != expected)
      launchError = QStringLiteral("执行配置变化，请从需求重新预览。");
    else if (browser) {
      // 与正式网页入口共用入账、权限复核、隔离取证及重复批次保护，禁止降级到无取证的普通派发。
      const auto workspace = plan["browserOption"].toObject()["workspace"].toString();
      if (stamp.isEmpty() || workspace.isEmpty() || routes::browserWorkspace(graph) != workspace)
        launchError = QStringLiteral("执行范围已变化，请重新预览。");
      else if (launchResolvedGraph(project, expected["version"].toInt(), expected["goal"].toString(),
                   graph, expected["team"].toString(), routes::runKey(project, target, plan["revision"].toInt() + 1), {}, false, workspace).isEmpty())
        launchError = m_error.isEmpty() ? QStringLiteral("未能启动本地交付，请核对批次记录。") : m_error;
    } else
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
  if (draftAfterBinding) {
    const auto issue = continueDraft();
    if (!issue.isEmpty()) return fail(issue);
  }
  if (!launchError.isEmpty())
    return fail(QStringLiteral("需求已保存，流程未启动。") + launchError);
  return {{"state", int(proposal::State::Applied)},
          {"result", target},
          {"kind", kind}};
}
} // namespace exagent::teams
