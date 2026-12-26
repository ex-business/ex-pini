#include "plugins/team_directory/orchestration/delivery/delivery_cycle.h"
#include "plugins/team_directory/skills/skill_catalog.h"
#include "project_orchestrator.h"
#include "runtime/workflow/delivery_plan.h"
#include "plugins/team_directory/configuration/configuration_defaults.h"
#include "domain/project/project_catalog.h"
#include "plugins/team_directory/employees/employee_configuration_store.h"
#include "plugins/team_directory/orchestration/requirements/project_requirement.h"
#include "project_routes.h"
#include "plugins/team_directory/runtime_helpers.h"
#include <QRegularExpression>
namespace exagent::teams {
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
  QJsonObject selected;
  for (auto v : config["routes"].toArray()) {
    auto r = v.toObject();
    if (r["intent"] == intent) {
      selected = r;
      break;
    }
    if (r["intent"] == routes::Default)
      selected = r;
  }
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
QVariantMap TeamRuntime::requirementRoute(const QString &project,
                                          const QString &requirement,
                                          int intent) {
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
  if (goal.size() > 4096)
    return {{"error", QStringLiteral("运行目标超过4096字符，请先拆分需求。")}};
  auto graph = plan["graph"].toObject();
  graph["requirementId"] = requirement;
  graph["requirementVersion"] = versions.size();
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
  QString standards;
  for (const auto &v : graph["nodes"].toArray()) {
    const auto node = v.toObject();
    // 只取已绑定标准图的独立验收条款，不从用户目标或节点名称猜测标准。
    if (deliveryPlan::stage(node)==deliveryPlan::Stage::Acceptance) {
      const auto parts=node["prompt"].toString().split(QStringLiteral("\n验收标准："));
      if (parts.size()==2 && parts.last().size()<=4096) standards=parts.last().trimmed();
    }
    if (node["deliveryMode"]!=int(deliveryPlan::Mode::Browser) ||
        (node["kind"]==5 && node["purpose"]!=1) ||
        (node["kind"]==1 && graph["routeBindings"].toObject()[node["id"].toString()].toObject()["workspace"]!=workspace)) {
      *error=QStringLiteral("本地网页交付要求同一授权工作区、标准八阶段和人工签收。");
      return {};
    }
  }
  auto description=QStringLiteral("本次交付根目录限定为 delivery-%1/，保留所有旧文件。").arg(key);
  auto criteria=QStringLiteral("按项目绑定流程逐项独立评审、隔离浏览器真实操作、复验本批成果，最终由用户签收。禁止故障模拟、员工取证脚本、单元测试、提交和发布。");
  reload();
  const auto prior=find(m_data,"requirements",id);
  // 保留原有网页取证和签收约束。旧请求重放仍按原文校验，不改已存需求。
  const auto original=prior["versions"].toArray();
  if (!standards.isEmpty() && (prior.isEmpty() ||
      (!original.isEmpty() && original.first().toObject()["description"]==goal+"\n"+description+"\n"+criteria))) {
    description+="\n"+criteria;
    criteria=standards;
  }
  if (prior.isEmpty()) {
    if (saveRequirement({{"id",id},{"project",project},{"revision",0},{"name",goal.left(120)},
          {"description",goal+"\n"+description},{"acceptance",criteria},
          {"state",int(orchestration::RequirementState::Confirmed)}}).isEmpty()) {
      *error=m_error;
      return {};
    }
  }
  // 同一请求重试仅允许原始输入，保存需求后再次核对可用任职，避免部分写入触发重复批次。
  auto plan=QJsonObject::fromVariantMap(requirementRoute(project,id,routes::Default));
  auto resolved=plan["graph"].toObject(), expected=graph;
  expected["requirementId"]=id;
  expected["requirementVersion"]=1;
  if (resolved!=expected || plan["team"]!=preview["team"] || plan["version"]!=preview["version"] ||
      plan["goal"]!=goal.left(120)+"\n"+goal+"\n"+description+"\n验收标准："+criteria ||
      plan["stamp"].toString().isEmpty()) {
    *error=QStringLiteral("需求或默认流程已变化，未启动。")+plan["error"].toString();
    return {};
  }
  if (launchResolvedGraph(project,plan["version"].toInt(),plan["goal"].toString(),resolved,
                          plan["team"].toString(),key,{},false,workspace).isEmpty()) {
    *error=m_error;
    return {};
  }
  return {{"id",key},{"requirement",id},{"bindingRevision",graph["bindingRevision"]},
          {"template",graph["templateId"]},{"version",plan["version"]},{"directory","delivery-"+key}};
}

QString TeamRuntime::runRequirementRoute(const QString &project,
                                         const QString &requirement, int intent,
                                         const QString &stamp) {
  auto p = requirementRoute(project, requirement, intent);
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
