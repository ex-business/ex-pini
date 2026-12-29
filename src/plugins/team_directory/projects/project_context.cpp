#include "plugins/team_directory/orchestration/delivery/evidence_items.h"
#include "plugins/team_directory/orchestration/delivery/web_capabilities.h"
#include "plugins/team_directory/orchestration/delivery/delivery_cycle.h"
#include "plugins/team_directory/skills/skill_catalog.h"
#include "project_orchestrator.h"
#include "runtime/workflow/delivery_plan.h"
#include "plugins/team_directory/configuration/configuration_defaults.h"
#include "domain/project/project_catalog.h"
#include "plugins/team_directory/employees/employee_configuration_store.h"
#include "plugins/team_directory/orchestration/requirements/project_requirement.h"
#include "project_routes.h"
#include "plugins/team_directory/orchestration/requirements/project_task.h"
#include "plugins/team_directory/runtime_helpers.h"
#include <QRegularExpression>
#include <QFileInfo>
namespace exagent::teams {
// 外部目录只有经用户确认才能初始化元数据。短任务仍可直接派发，启动时先告知长文档限制。
static QString handoffWarning(const WorkspaceBinding *binding) {
  if (binding) {
    const QFileInfo meta(binding->path+"/.pini");
    if (meta.isDir() && !meta.isSymLink() && meta.isWritable() && meta.isExecutable()) return {};
  }
  return QStringLiteral("工作区缺少可写的 .pini 目录，超过 65536 字符的任务可能暂停。请先核对项目资源初始化与目录权限。");
}
using namespace runtime_detail;
QString routes::runKey(const QString &project, const QString &requirement,
                       int revision) {
  return QUuid::createUuidV5(
             QUuid("{23fb2bff-ca95-4f25-a400-ae15d87f60e9}"),
             (project + ":" + requirement + ":" + QString::number(revision))
                 .toUtf8())
      .toString(QUuid::WithoutBraces);
}
// 仅在本机项目配置或已授权团队范围内提供目录。禁止复制技能正文、记忆、账号及授权记录。
QJsonObject TeamRuntime::capabilityContext(const QString &project,
                                           const QString &workspace,
                                           const QString &team, bool local) {
  if (project.isEmpty() || project == ProjectCatalog::inboxId() ||
      !m_host.chat.projects()->catalog.find(project) ||
      !m_directory.error().isEmpty())
    return {};
  QString error;
  auto store = routes::load(&error);
  if (!error.isEmpty())
    return {};
  auto d = QJsonObject::fromVariantMap(m_directory.data());
  const auto center=skills::load(&error);
  if(!error.isEmpty())return {};
  QJsonArray teams, people, skills;
  QSet<QString> ids;
  for (auto v : d["bindings"].toArray()) {
    auto b = v.toObject();
    auto id = b["teamId"].toString();
    if (b["projectId"] != project || b["state"] != 1 ||
        (!local && team != id) || ids.contains(id))
      continue;
    auto t = find(d, "teams", id);
    if (t.isEmpty())
      continue;
    ids.insert(id);
    teams.append(QJsonObject{{"id", id}, {"name", t["name"]}});
  }
  auto config = routes::config(store, project);
  // 尚未授权的团队只能由本机项目显式选中，关联本身不产生任何执行能力。
  auto selected = config["team"].toString();
  if (local && !ids.contains(selected) && configuration::unbound(d, selected)) {
    ids.insert(selected);
    teams.append(QJsonObject{{"id", selected},
                             {"name", find(d, "teams", selected)["name"]}});
  }
  if (!local && !ids.contains(team))
    return {};
  if (!local && !ids.contains(config["team"].toString()))
    config = {};
  for (auto v : d["members"].toArray()) {
    auto m = v.toObject();
    if (!ids.contains(m["teamId"].toString()))
      continue;
    auto p = find(d, "positions", m["positionId"].toString()),
         g = find(d, "grades", m["gradeId"].toString());
    // 项目目录只给出通用技能标识，节点范围必须另选发布版，不能混入其他任务。
    QString issue;
    const auto personal = EmployeeConfigurationStore(rootPath()+"/employee-configurations")
                              .read(m["id"].toString(), &issue);
    auto position = p["skills"].toArray();
    for (const auto &v : g["skills"].toArray()) position.append(v);
    const auto resolved = exagent::teams::skills::resolve(center,m["teamId"].toString(),
        project,personal["skills"].toArray(),position);
    const auto refs = resolved.ids;
    people.append(QJsonObject{{"name", m["name"]},
                              {"team", m["teamId"]},
                              {"role", p["name"]},
                              {"grade", g["name"]},
                              {"model", g["model"]},
                              {"skills", refs}, {"skillsPartial",issue.isEmpty()?0:1}});
    if (people.size() >= 64)
      break;
  }
  if (!workspace.isEmpty()) {
    auto list =
        m_host.invoke("skills.list",
                      {{"project", project}, {"workspace", workspace}}, &error);
    for (auto v : list["items"].toArray())
      skills.append(v.toObject()["id"]);
  }
  QJsonArray templates;
  for (auto v : routes::catalog(store)) {
    auto t = v.toObject();
    bool bound = false;
    for (auto r : config["routes"].toArray())
      if (r.toObject()["id"] == t["id"]) {
        bound = true;
        t["roles"] = routes::version(store, t["id"].toString(),
                                     r.toObject()["version"].toInt())["roles"];
      }
    if (local || bound)
      templates.append(t);
  }
  auto record = workflowGraph(project);
  QJsonObject workflow{{"name", record["graph"].toMap()["name"].toString()},
                       {"revision", record["revision"].toInt()},
                       {"published", record["versions"].toList().size()}};
  QJsonObject c{{"workflow", workflow}, {"teams", teams}, {"employees", people},
                {"skillIds", skills}, {"binding", config}, {"templates", templates}};
  if (local) {
    c["choices"] = orchestrator::choices(d, teams);
    QJsonArray authorized;
    for (const auto &v : d["bindings"].toArray()) {
      const auto b = v.toObject();
      if (b["projectId"] == project && b["state"] == 1 && !authorized.contains(b["teamId"]))
        authorized.append(b["teamId"]);
    }
    c["authorizedTeams"] = authorized;
    int active = 0;
    for (const auto &w : m_host.chat.projects()->catalog.find(project)->workspaces)
      if (m_host.chat.projects()->available(project, w.id)) ++active;
    c["workspaceCount"] = active;
    c["issues"] = orchestrator::gaps(c);
  }
  return c;
}
QVariantMap TeamRuntime::projectRouting(const QString &project) {
  m_directory.reload();
  auto c = capabilityContext(project, {}, {}, true);
  if (c.isEmpty())
    return {{"error", QStringLiteral("项目或流程库不可用。")}};
  auto d = QJsonObject::fromVariantMap(m_directory.data());
  QString error;
  auto store = routes::load(&error);
  QJsonArray catalog;
  for (auto v : c["templates"].toArray()) {
    auto t = v.toObject();
    QJsonArray roles;
    for (auto ver :
         find(store, "templates", t["id"].toString())["versions"].toArray())
      roles.append(ver.toObject()["roles"]);
    t["versions"] = roles;
    catalog.append(t);
  }
  c["templates"] = catalog;
  auto record = workflowGraph(project);
  auto a = record["versions"].toList();
  c["revision"] = record["revision"].toInt();
  c["draft"] = record["graph"].toMap()["name"].toString();
  QJsonObject roles;
  for (auto v : d["members"].toArray()) {
    auto m = v.toObject();
    for (auto t : c["teams"].toArray())
      if (t.toObject()["id"] == m["teamId"])
        roles[m["id"].toString()] =
            find(d, "positions", m["positionId"].toString())["name"];
  }
  c["roles"] = roles;
  c["published"] = a.size();
  if (!a.isEmpty())
    c["name"] = a.last().toMap()["graph"].toMap()["name"].toString();
  return c.toVariantMap();
}
// 专项流程优先，否则沿用默认流程。确认卡与派发共用选择规则，回退也必须执行实际模板的授权检查。
QJsonObject routes::selectedRoute(const QJsonObject &config, int intent) {
  QJsonObject fallback;
  for (const auto &entry : config["routes"].toArray()) {
    const auto route = entry.toObject();
    if (route["intent"] == intent) return route;
    if (route["intent"] == Default) fallback = route;
  }
  return fallback;
}
QJsonObject TeamRuntime::resolveRoute(const QString &project,
                                      const QJsonObject &config, int intent,
                                      QString *error) {
  auto store = routes::load(error);
  if (!error->isEmpty())
    return {};
  auto d = QJsonObject::fromVariantMap(m_directory.data());
  auto input = config;
  input.remove("revision");
  *error = routes::validate(store, d, project, input);
  if (!error->isEmpty())
    return {};
  const auto selected = routes::selectedRoute(config, intent);
  if (selected.isEmpty()) {
    *error = QStringLiteral("请先为项目绑定默认流程。");
    return {};
  }
  auto graph = routes::version(store, selected["id"].toString(),
                               selected["version"].toInt())["graph"]
                   .toObject();
  auto nodes = graph["nodes"].toArray();
  QStringList assignments, missing;
  QSet<QString> staffed;
  for (auto v : d["members"].toArray()) {
    auto m = v.toObject();
    if (m["teamId"] == config["team"])
      staffed.insert(find(d, "positions", m["positionId"].toString())["name"]
                         .toString()
                         .trimmed());
  }
  QJsonObject bindingMap, employeeBindings;
  QMap<QString, QJsonObject> byEmployee;
  // 需求流程的并行汇合按真实运行规则识别验证节点，不改变模板或已固定的运行版本。
  QMap<QString, QList<ExecutionSnapshot>> candidates;
  // 只在运行前复核有效任职。重名、重复工作区或缺岗均不猜测，不自动扩大授权。
  for (auto v : m_data["bindings"].toArray()) {
    auto b = v.toObject();
    LocalAssignmentContext ctx;
    QString why;
    if (b["project"] != project || !validateBinding(b, &ctx, &why) ||
        ctx.projectId != project ||
        ctx.execution.teamId != config["team"].toString())
      continue;
    byEmployee.insert(ctx.execution.memberId, b);
    employeeBindings[ctx.execution.memberId] =
        QJsonObject{{"id", b["id"]},
                    {"workspace", b["workspace"]},
                    {"settingsDigest", b["settingsDigest"]}};
    candidates[find(d, "positions", ctx.execution.positionId)["name"]
                   .toString()
                   .trimmed()]
        .append(ctx.execution);
  }
  for (int i = 0; i < nodes.size(); ++i) {
    auto n = nodes[i].toObject();
    if (n["kind"] != 1)
      continue;
    auto role = n["role"].toString();
    auto matches = candidates.value(role);
    // 模板只携带同岗调度偏好，员工名单必须在目标项目内重新解析。重名岗位与多工作区不合并。
    // 读取可选字段不能插入 null，否则预览通过后启动会拒绝默认固定岗。
    if(n.value("staffMode")==1 && matches.size()>1 && matches.size()<=8) {
      const auto primary=matches.first();
      QSet<QString> seen{primary.memberId};
      QJsonArray alternates;
      for(int j=1;j<matches.size();++j) {
        const auto &other=matches.at(j);
        if(seen.contains(other.memberId) || other.positionId!=primary.positionId ||
           other.gradeProfileId!=primary.gradeProfileId ||
           byEmployee[other.memberId]["workspace"]!=byEmployee[primary.memberId]["workspace"]) break;
        seen.insert(other.memberId);
        alternates.append(other.memberId);
      }
      if(alternates.size()==matches.size()-1) {
        n["standbys"]=alternates;
        matches.resize(1);
        for(const auto &value:alternates)
          assignments << role + QStringLiteral(" · 候选 → ") + find(d,"members",value.toString())["name"].toString();
      }
    }
    if (matches.size() != 1) {
      // 未授权不能当作缺员，否则会反复建立重复岗位。
      missing
          << role + " · " +
                 (matches.size() > 1
                      ? QStringLiteral("多个有效任职，请保留唯一执行绑定")
                  : staffed.contains(role)
                      ? QStringLiteral("已有员工，请核对职级、任职与项目授权")
                      : QStringLiteral("缺少员工，请在团队会话提出补员方案"));
      continue;
    }
    auto id = matches.first().memberId;
    // 在保存新需求之前发现验证岗误配写权限，启动时仍会重新校验任职。
    QString issue;
    if (delivery::cycleCheck(graph, n["id"].toString(), true) &&
        !checkVerifier(byEmployee.value(id), &issue)) {
      missing << role + QStringLiteral(" · ") + issue;
      continue;
    }
    // 预览戳同时固定候选自己的会话，不能在确认后换绑同名员工。
    auto route = employeeBindings[id].toObject();
    QJsonObject alternates;
    for (const auto &member : n.value("standbys").toArray())
      alternates[member.toString()] = employeeBindings.value(member.toString());
    if (!alternates.isEmpty()) route["standbys"] = alternates;
    bindingMap[n["id"].toString()] = route;
    n["employee"] = id;
    nodes[i] = n;
    assignments
        << role + " → " + find(d, "members", id)["name"].toString() + " · " +
               employeeBindings[id].toObject()["workspace"].toString().left(8);
  }
  missing.removeDuplicates();
  assignments.removeDuplicates();
  if (!missing.isEmpty()) {
    *error =
        QStringLiteral("请在团队会话补齐或消除重复任职，并单独核对项目授权：%1")
            .arg(missing.join("、"));
    return {
        {"name", find(store, "templates", selected["id"].toString())["name"]},
        {"version", selected["version"]},
        {"issues", missing.join("\n")},
        {"assignments", assignments.join("、")}};
  }
  graph["nodes"] = nodes;
  QStringList steps;
  for (auto v : nodes) {
    auto n = v.toObject();
    auto line = n["name"].toString();
    if (n["kind"] == 1)
      line += " · " + n["role"].toString() + "\n" + n["prompt"].toString();
    steps << line;
  }
  // 固定工作区和任职，预览后同一员工重新绑定也必须重新确认。
  graph["routeBindings"] = bindingMap;
  graph["templateId"] = selected["id"];
  graph["bindingRevision"] = config["revision"];
  return {{"steps", steps.join("\n")},
          {"graph", graph},
          {"team", config["team"]},
          {"version", selected["version"]},
          {"name", find(store, "templates", selected["id"].toString())["name"]},
          {"assignments", assignments.join("、")}};
}
// 拆分、协作和浏览器验收均使用 gapId。先按原文登记已有编号，再补齐无编号行，不能覆盖或猜测重号。
static QString webCriteria(const QString &text, QStringList &codes, QString &issue) {
  auto lines = text.split('\n');
  QSet<QString> used;
  for (const auto &line : lines) {
    const auto code = delivery::gapId(line);
    if (code.isEmpty()) continue;
    // 拆分标题为“8 · 编号 · 补充复审”，与 120 字符的任务标题上限保持一致。
    if (code.size() + QStringLiteral("8 ·  · 补充复审").size() > 120) {
      issue = QStringLiteral("验收编号过长，无法生成协作任务标题，请缩短编号。");
      return {};
    }
    if (used.contains(code)) {
      issue = QStringLiteral("验收编号 %1 重复，请让 AI 为每条标准分配唯一编号。").arg(code);
      return {};
    }
    used.insert(code);
  }
  int next = 1;
  for (auto &line : lines) {
    if (line.trimmed().isEmpty()) continue;
    auto code = delivery::gapId(line);
    if (code.isEmpty()) {
      do {
        code = QStringLiteral("RQ%1").arg(next++, 2, 10, QLatin1Char('0'));
      } while (used.contains(code));
      used.insert(code);
      line.prepend(code + QStringLiteral("｜"));
    }
    codes.append(code);
  }
  if (codes.isEmpty() || codes.size() > delivery::graphItemLimit) {
    issue = QStringLiteral("请将验收标准整理为 1 至 %1 条，每条独立一行。").arg(delivery::graphItemLimit);
    return {};
  }
  const auto result = lines.join('\n');
  if (result.size() > 4096) issue = QStringLiteral("补齐编号后验收标准超过 4096 字符，请先精简。");
  return result;
}
// 规划会话和已保存草稿共享同一份取证预检、目录边界及编号，预览时不改写原需求。
QJsonObject TeamRuntime::webOption(const QJsonObject &payload, const QString &folder, const QString &workspace,
                                   QJsonObject graph, const QString &requirement, QString &issue) const {
  QStringList codes;
  const auto criteria = issue.isEmpty() ? webCriteria(payload["acceptance"].toString(), codes, issue) : QString{};
  // 新草稿可能照抄了上一批的宿主指令。保留正文供核对，禁止向同一目标追加两套目录或编号。
  const auto directoryPrefix = QStringLiteral("本次交付根目录限定为 ");
  const auto criteriaPrefix = QStringLiteral("本批拆分、协作、取证和验收只用以下编号：");
  for (const auto key : {"name", "description", "acceptance"}) {
    const auto value = payload[key].toString();
    if (issue.isEmpty() && (value.contains(directoryPrefix + QStringLiteral("delivery-")) ||
                            value.contains(criteriaPrefix)))
      issue = QStringLiteral("草稿含旧批次的交付目录或编号指令。请移除这些指令，保留需求和验收标准，再确认启动。");
  }
  if (issue.isEmpty()) issue = delivery::web::preflight(
      payload["name"].toString() + "\n" + payload["description"].toString(), QStringLiteral("需求"));
  if (issue.isEmpty()) issue = delivery::web::preflight(criteria);
  const auto boundary = directoryPrefix + folder +
      QStringLiteral("/，保留所有旧文件。仅本地离线交付，禁止故障模拟、员工取证脚本、单元测试、提交和发布。\n") +
      criteriaPrefix + codes.join(QStringLiteral("、")) +
      QStringLiteral("。code 必须逐字选用其中一项，不使用模板示例、章节序号或其他编号。");
  const auto goal = payload["name"].toString() + "\n" + payload["description"].toString() +
      "\n" + boundary + QStringLiteral("\n验收标准：") + criteria;
  if (issue.isEmpty() && workspace.isEmpty())
    issue = QStringLiteral("本地网页交付要求同一授权工作区、标准八阶段和人工签收。");
  if (issue.isEmpty() && goal.size() > 4096)
    issue = QStringLiteral("交付目标含目录约束共 %1 字符，超出上限 %2 字符。请先让 AI 精简说明，保留验收标准。")
                .arg(goal.size()).arg(goal.size() - 4096);
  // 先按需求图拼出实际员工任务，不能等确认版落盘才发现节点或项目任务容量超限。
  // 此处只作预检；正式注册仍在持锁事务内重新核对图、权限及并发占用。
  if (issue.isEmpty()) issue = orchestration::graphIdentityIssue(m_data,folder.mid(QStringLiteral("delivery-").size()));
  if (issue.isEmpty()) issue = orchestration::graphCapacityIssue(m_data,graph,true);
  if (issue.isEmpty()) issue = m_store.historyCapacityIssue(m_data.value("graphRuns").toArray().size());
  if (issue.isEmpty()) {
    graph["requirementId"]=requirement;
    for (const auto &entry : graph["nodes"].toArray()) {
      const auto node=entry.toObject();
      if (node["kind"]!=1) continue;
      const bool verifier=delivery::cycleCheck(graph,node["id"].toString());
      issue=delivery::promptLimitIssue(graph,node,deliveryPrompt(goal,node,true,false,verifier));
      if (!issue.isEmpty()) break;
    }
  }
  return {{"goal", goal}, {"boundary", boundary}, {"criteria", criteria}};
}
QVariantMap TeamRuntime::requirementRoute(const QString &project,
                                          const QString &requirement,
                                          int intent) {
  return buildRequirementRoute(project, requirement, intent, true);
}
QVariantMap TeamRuntime::buildRequirementRoute(const QString &project, const QString &requirement,
                                              int intent, bool previewWeb) {
  m_directory.reload();
  reload();
  auto r = find(m_data, "requirements", requirement);
  auto versions = r["versions"].toArray();
  if (!writable() || !m_directory.error().isEmpty() ||
      r["project"] != project || versions.isEmpty() || intent < -1 ||
      intent > 3)
    return {{"error", QStringLiteral("需求或项目不可用。")}};
  auto v = versions.last().toObject();
  if (v["state"] == int(orchestration::RequirementState::Accepted))
    return {{"error", QStringLiteral("需求已验收，请先创建新版需求。")}};
  QString error;
  auto store = routes::load(&error);
  if (!error.isEmpty())
    return {{"error", error}};
  auto c = routes::config(store, project);
  const int requestedIntent = intent;
  if (intent == -1) {
    auto title = v["name"].toString().toLower();
    if (title.contains(QRegularExpression("审查|评审|review")))
      intent = routes::Review;
    else if (title.contains(QRegularExpression("修复|故障|bug|fix")))
      intent = routes::Bug;
    else if (title.contains(QRegularExpression("新增|开发|实现|feature")))
      intent = routes::Feature;
  }
  auto plan = resolveRoute(project, c, intent, &error);
  if (!error.isEmpty()) {
    plan["error"] = plan.contains("issues")
                        ? QStringLiteral("任职尚未就绪，未启动流程。")
                        : error;
    return plan.toVariantMap();
  }
  auto goal = v["name"].toString() + "\n" + v["description"].toString() +
              "\n验收标准：" + v["acceptance"].toString();
  auto graph = plan["graph"].toObject();
  graph["requirementId"] = requirement;
  graph["requirementVersion"] = versions.size();
  bool browser = false;
  for (const auto &node : graph["nodes"].toArray())
    if (node.toObject()["deliveryMode"] == int(deliveryPlan::Mode::Browser)) browser = true;
  if (previewWeb && browser) {
    // 必须按实际解析到的模板判定，专项意图回退默认流程时也不能绕过本批授权。
    if (routes::selectedRoute(c, intent)["intent"] != int(routes::Default))
      return {{"error", QStringLiteral("本地网页交付只支持项目默认流程。请核对默认流程。")}};
    if (v["state"] != int(orchestration::RequirementState::Draft))
      return {{"error", QStringLiteral("请先核对该版本的运行记录。重新交付须先保存不含旧交付目录的新草稿。")}};
    if (versions.size() >= 64)
      return {{"error", QStringLiteral("需求版本已达上限，无法追加确认版，请另建需求。")}};
    for (const auto &entry : m_data["graphRuns"].toArray()) {
      const auto run = entry.toObject();
      const auto prior = run["graph"].toObject();
      if (run["project"] == project && prior["requirementId"] == requirement &&
          (run["state"] == 1 || run["state"] == 2 || run["state"] == 7 ||
           prior["requirementVersion"] == versions.size()))
        return {{"error", QStringLiteral("需求已有运行记录，请先核对原批次，不能重复启动。")}};
    }
    const auto workspace = routes::browserWorkspace(graph);
    const auto folder = "delivery-" + routes::runKey(project, requirement, versions.size() + 1);
    const auto option = webOption(v, folder, workspace, graph, requirement, error);
    if (!error.isEmpty()) return {{"error", error}};
    const QJsonObject record{{"id",requirement},{"project",project},{"revision",versions.size()},
                             {"name",v["name"]},{"description",v["description"].toString() + "\n" + option["boundary"].toString()},
                             {"acceptance",option["criteria"]},{"state",int(orchestration::RequirementState::Confirmed)}};
    graph["requirementVersion"] = versions.size() + 1;
    goal = option["goal"].toString();
    plan["localWeb"] = QJsonObject{{"intent",requestedIntent},{"record",record},{"workspace",workspace},{"directory",folder},
                                    {"capabilities",delivery::web::capabilitySummary()},
                                    {"scope",handoffWarning(m_host.chat.projects()->catalog.workspace(project,workspace))+QStringLiteral("确认后将另存本批确认版，允许宿主在工作区保存交接副本、用隔离浏览器离线操作并保留截图。最终由你签收。")}};
  }
  if (goal.size() > 4096)
    return {{"error", QStringLiteral("运行目标超过4096字符，请先拆分需求。")}};
  plan["graph"] = graph;
  plan["goal"] = goal;
  plan["directoryRevision"] =
      QJsonObject::fromVariantMap(m_directory.data())["revision"];
  plan["stamp"] =
      QString::fromLatin1(QCryptographicHash::hash(QJsonDocument(plan).toJson(
                                                       QJsonDocument::Compact),
                                                   QCryptographicHash::Sha256)
                              .toHex());
  return plan.toVariantMap();
}
// 会话确认与一句话交付共用同一工作区和签收限制，不能把普通流程当成离线取证流程。
QString routes::browserWorkspace(const QJsonObject &graph) {
  if (!deliveryPlan::validate(graph).isEmpty()) return {};
  QString workspace;
  const auto bindings = graph["routeBindings"].toObject();
  for (const auto &entry : graph["nodes"].toArray()) {
    const auto node = entry.toObject();
    if (node["deliveryMode"] != int(deliveryPlan::Mode::Browser) ||
        (node["kind"] == 5 && node["purpose"] != 1)) return {};
    if (node["kind"] != 1) continue;
    const auto id = bindings[node["id"].toString()].toObject()["workspace"].toString();
    if (id.isEmpty() || (!workspace.isEmpty() && workspace != id)) return {};
    workspace = id;
  }
  return workspace;
}
// 同一份验收正文用于授权预览与正式启动；保留旧批次的兼容分支。
QString routes::webStandards(const QJsonObject &graph,bool &invalidStandards) {
  QString standards;
  invalidStandards=false;
  for (const auto &v : graph["nodes"].toArray()) {
    const auto node = v.toObject();
    // 只取已绑定标准图的独立验收条款，不从用户目标或节点名称猜测标准。
    if (deliveryPlan::stage(node)==deliveryPlan::Stage::Acceptance) {
      const auto parts=node["prompt"].toString().split(QStringLiteral("\n验收标准："));
      invalidStandards=parts.size()>2 || (parts.size()==2 && parts.last().size()>4096);
      if (parts.size()==2 && parts.last().size()<=4096) standards=parts.last().trimmed();
    }
  }
  return standards;
}
QString routes::webFallback() {
  return QStringLiteral("按项目绑定流程逐项独立评审、隔离浏览器真实操作、复验本批成果，最终由用户签收。禁止故障模拟、员工取证脚本、单元测试、提交和发布。");
}

// 一句话交付只认项目的默认路由。模板、修订、工作区任一不符都不能转为直接运行草稿。
QJsonObject TeamRuntime::startLocalWeb(const QJsonObject &request, QString *error) {
  const auto project = request["project"].toString(), workspace = request["workspace"].toString();
  const auto goal = request["goal"].toString().trimmed(), id = request["request"].toString();
  const auto key = routes::runKey(project,id,1);
  const auto binding = QJsonObject::fromVariantMap(projectRouting(project).value("binding").toMap());
  const auto preview = resolveRoute(project,binding,routes::Default,error);
  const auto graph = preview["graph"].toObject();
  if (!error->isEmpty()) return {};
  if (goal.isEmpty() || goal.size()>1200 || QUuid(id).isNull() || QUuid(id).toString(QUuid::WithoutBraces)!=id ||
      workspace.isEmpty() || request["revision"]!=graph["bindingRevision"] ||
      request["template"]!=graph["templateId"] || request["version"]!=preview["version"] ||
      graph["nodes"].toArray().isEmpty() || !deliveryPlan::validate(graph).isEmpty()) {
    *error=QStringLiteral("请核对需求、项目默认流程和当前绑定修订。");
    return {};
  }
  bool invalidStandards=false;
  const auto standards=routes::webStandards(graph,invalidStandards);
  if (routes::browserWorkspace(graph)!=workspace) {
    *error=QStringLiteral("本地网页交付要求同一授权工作区、标准八阶段和人工签收。");
    return {};
  }
  const auto folder="delivery-"+key;
  const auto fallback=routes::webFallback();
  reload();
  const auto prior=find(m_data,"requirements",id);
  const auto original=prior["versions"].toArray();
  const auto previous=original.isEmpty() ? QJsonObject{} : original.first().toObject();
  const auto legacy=goal+QStringLiteral("\n本次交付根目录限定为 ")+folder+QStringLiteral("/，保留所有旧文件。");
  QString description, criteria;
  // 仅对精确匹配旧版原文的请求沿用旧编号，不改动已保存版本。模板、团队和目标还要在下方复核。
  if (previous["description"]==legacy && previous["acceptance"]==fallback) {
    description=legacy;
    criteria=fallback;
  } else if (!standards.isEmpty() && previous["description"]==legacy+"\n"+fallback &&
             previous["acceptance"]==standards) {
    description=legacy+"\n"+fallback;
    criteria=standards;
  } else {
    if (invalidStandards) {
      *error=QStringLiteral("独立验收条款重复或超过4096字符，请核对流程模板。");
      return {};
    }
    // 与会话和草稿共用编号、目录及总长预检。写入确认版前即拦截重号和超限，避免占用请求号。
    const auto body=standards.isEmpty() ? goal : goal+"\n"+fallback;
    const QJsonObject payload{{"name",goal.left(120)},{"description",body},
                              {"acceptance",standards.isEmpty() ? fallback : standards}};
    const auto option=webOption(payload,folder,workspace,graph,id,*error);
    if (!error->isEmpty()) return {};
    description=body+"\n"+option["boundary"].toString();
    criteria=option["criteria"].toString();
  }
  if (prior.isEmpty()) {
    if (storeRequirement({{"id",id},{"project",project},{"revision",0},{"name",goal.left(120)},
          {"description",description},{"acceptance",criteria},
          {"state",int(orchestration::RequirementState::Confirmed)}},graph).isEmpty()) {
      *error=m_error;
      return {};
    }
  }
  // 同一请求重试仅允许原始输入，保存需求后再次核对可用任职，避免部分写入触发重复批次。
  auto plan=QJsonObject::fromVariantMap(buildRequirementRoute(project,id,routes::Default,false));
  auto resolved=plan["graph"].toObject(), expected=graph;
  expected["requirementId"]=id;
  expected["requirementVersion"]=1;
  if (resolved!=expected || plan["team"]!=preview["team"] || plan["version"]!=preview["version"] ||
      plan["goal"]!=goal.left(120)+"\n"+description+"\n验收标准："+criteria ||
      plan["stamp"].toString().isEmpty()) {
    *error=QStringLiteral("需求或默认流程已变化，未启动。")+plan["error"].toString();
    return {};
  }
  if (launchResolvedGraph(project,plan["version"].toInt(),plan["goal"].toString(),resolved,
                          plan["team"].toString(),key,{},false,workspace).isEmpty()) {
    *error=m_error;
    return {};
  }
  QJsonObject result{{"id",key},{"requirement",id},{"bindingRevision",graph["bindingRevision"]},
                     {"template",graph["templateId"]},{"version",plan["version"]},{"directory","delivery-"+key}};
  const auto warning=handoffWarning(m_host.chat.projects()->catalog.workspace(project,workspace));
  if (!warning.isEmpty()) result["handoffWarning"]=warning;
  return result;
}

QString TeamRuntime::runLocalWebRoute(const QString &project, const QString &requirement,
                                      int intent, const QString &stamp) {
  auto expected = QJsonObject::fromVariantMap(requirementRoute(project, requirement, intent));
  // 预览后若名额被其他批次占用，直接说明阻断原因，避免误导用户反复确认授权。
  if (!expected.value("error").toString().isEmpty()) return expected.value("error").toString();
  const auto option = expected.take("localWeb").toObject();
  const auto workspace = option["workspace"].toString();
  if (stamp.isEmpty() || expected.take("stamp").toString() != stamp || workspace.isEmpty())
    return QStringLiteral("需求、任职或网页交付范围已变化，请重新预览并确认本批授权。");
  // 确认版使用草稿修订号做并发校验。保存后按原模板再核对，不将旧授权套给新修订。
  if (storeRequirement(option["record"].toObject().toVariantMap(),expected["graph"].toObject()).isEmpty()) return m_error;
  auto actual = QJsonObject::fromVariantMap(buildRequirementRoute(project, requirement, routes::Default, false));
  const auto graph = expected["graph"].toObject();
  if (actual.take("stamp").toString().isEmpty() || actual != expected ||
      routes::browserWorkspace(graph) != workspace)
    return QStringLiteral("确认版已保存，执行范围已变化，未启动。请核对需求及默认流程。");
  const auto key = routes::runKey(project, requirement, graph["requirementVersion"].toInt());
  if (launchResolvedGraph(project, expected["version"].toInt(), expected["goal"].toString(), graph,
                          expected["team"].toString(), key, {}, false, workspace).isEmpty())
    return QStringLiteral("确认版已保存，请核对批次 %1 的运行记录，勿重复启动。").arg(key) + m_error;
  return {};
}
QString TeamRuntime::runRequirementRoute(const QString &project,
                                         const QString &requirement, int intent,
                                         const QString &stamp) {
  auto p = requirementRoute(project, requirement, intent);
  if (p.contains("localWeb"))
    return QStringLiteral("网页交付须逐批授权。请核对 flows.preview 的 localWeb 范围，再使用 flows.run-local-web。");
  if (stamp.isEmpty() || p["stamp"].toString() != stamp)
    return QStringLiteral("需求、任职或流程已变化，请重新预览。");
  auto graph = QJsonObject::fromVariantMap(p["graph"].toMap());
  // 同一需求修订仅启动一次，崩溃后重试命中原批次。
  auto key =
      routes::runKey(project, requirement, graph["requirementVersion"].toInt());
  return launchResolvedGraph(project, p["version"].toInt(),
                             p["goal"].toString(), graph, p["team"].toString(),
                             key)
                 .isEmpty()
             ? m_error
             : QString{};
}
} // namespace exagent::teams
