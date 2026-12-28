#include "application/project/project_resource_manager.h"
#include "plugins/team_directory/configuration/configuration_defaults.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/skills/skill_catalog.h"
#include "project_routes.h"
#include "runtime/workflow/delivery_plan.h"
#include <QDir>
#include <QDirIterator>
#include <QRegularExpression>
#include <QScopeGuard>

namespace exagent::teams {
using namespace runtime_detail;
namespace {
struct Role {
  QString name, person, skill, instructions;
};
const QList<Role> roles{
    {"前端开发", "陆宸", "pini-web-build",
     "依据通过的需求与设计实现离线交互。先确认共享状态、输入边界与回退行为，更"
     "新后逐条核对统计和可见反馈。"},
    {"视觉设计", "林音", "pini-web-design",
     "以用户主要操作组织页面。给出原创视觉、尺寸与状态规范，验证紧凑布局、文字"
     "对比、焦点与悬停。"},
    {"独立评审", "顾远", "pini-web-review",
     "从原目标独立检查本轮交接。复算边界，提出可复现的问题和明确修改要求；复审"
     "核对每项整改，不替代最终实测。"},
    {"需求策划", "夏青", "pini-web-planning",
     "从一句目标自主定义产品范围、主要对象、领域约束和异常反馈。把合理假设写清"
     "，明确每个验收编号的可观测成功条件。"},
    {"独立验收", "何安", "pini-web-verification",
     "独立设计操作路径，核对本版页面、源码、每组原始实拍与记录。分开记录失败与"
     "缺证，不沿用旧版结论。"}};
const QJsonArray readAccess{"project.discover",  "repository.read",
                            "execution.run",     "conversation.read",
                            "conversation.send", "artifact.read",
                            "review.create"};
const QJsonArray writeAccess = [] {
  auto access = readAccess;
  for (const auto *cap :
       {"repository.write", "knowledge.propose", "artifact.write", "git.stage",
        "git.commit", "git.merge", "git.push"})
    access.append(cap);
  return access;
}();
QString acceptance(const QString &goal) {
  QString body = QStringLiteral("AC01｜直接离线打开，原创界面完整，标准和紧凑 "
                                "PC 视口可操作，无外部依赖。\n");
  if (goal.contains(QRegularExpression("游戏|解谜|闯关|小游戏")))
    return body + QStringLiteral("AC02｜从开始到关键玩法和状态变化有真实操作证"
                                 "据，规则和反馈一致。\nAC03｜验证边界输入、结"
                                 "算或阶段完成，重开后本局恢复初始状态。");
  if (goal.contains(QRegularExpression("调度|排程|调配|管理|排班")))
    return body +
           QStringLiteral(
               "AC02｜组合筛选并核对选中值与匹配结果，完成核心业务操作，核对共享资源、明细及汇总联动。\nAC03｜实际"
               "触发一次约束拦截并核对无误写，调整和撤销后统计正确。");
  return body +
         QStringLiteral(
             "AC02｜按用户目标走完主要使用路径，内容与交互结果可直接核对。\nAC0"
             "3｜验证次要路径、返回操作及键盘可达性，确认界面状态一致。");
}
QJsonObject webGraph(const QString &criteria, const QStringList &members,
                     QVariantMap &positions) {
  // 使用与项目编排助手相同的阶段、审批和独立复验协议，预览时用岗位占位。
  QJsonObject input{
      {"mode", int(deliveryPlan::Mode::Browser)},
      {"name", "自主交付 · 离线网页"},
      {"scope",
       "仅交付本地离线 PC "
       "网页，按目标自主决定细节，使用原创本地素材和示例内容。仅开发在交付目录"
       "写入，入口 "
       "index.html。禁止安装、联网、员工取证脚本、故障模拟、单元测试、Git "
       "操作与发布。"
       // 离线宿主只能操作网页内目标。系统弹层不可定位，按键完成也不能证明选值改变。
       "宿主离线浏览器支持网页内点击与按键，无法可靠操作系统菜单、原生 select 弹层或系统对话框。"
       "策划、设计、评审须核对关键路径可操作性。用户未指定控件时，筛选、选项和确认请用可聚焦的页内按钮组或页内列表，"
       "呈现选中值、结果及重置反馈，保留键盘支持。开发和验收必须用实际操作及前后画面证明状态变化，不能仅凭动作成功判通过。"},
      {"criteria", criteria}};
  const QStringList keys{"developer", "designer", "reviewer", "planner",
                         "tester"};
  for (int i = 0; i < roles.size(); ++i)
    input[keys[i]] = members.isEmpty() ? roles[i].name : members.at(i);
  QString error;
  auto graph = deliveryPlan::build(input, &error);
  if (!error.isEmpty())
    return {};
  auto nodes = graph["nodes"].toArray();
  for (int i = 0; i < nodes.size(); ++i) {
    auto node = nodes[i].toObject();
    if (node["kind"] != 1)
      continue;
    const auto stage = deliveryPlan::stage(node);
    const int job = keys.indexOf(deliveryPlan::role(stage));
    if (job < 0)
      return {};
    positions[node["id"].toString()] = roles[job].name;
    if (members.isEmpty()) {
      node["employee"] = "";
      node["role"] = roles[job].name;
    }
    if (stage == deliveryPlan::Stage::Development) {
      auto prompt = node["prompt"].toString();
      prompt.insert(
          prompt.indexOf('\n') + 1,
          QStringLiteral(
              "PINI_COLLAB=1\n先自主拆分，遇到跨岗依赖请相关员工答疑。"));
      node["prompt"] = prompt;
    }
    nodes[i] = node;
  }
  graph["nodes"] = nodes;
  return graph;
}

// 只复用完全相同的公开流程。用户调整过的节点、提示和审批边界不能被同名模板替换。
QJsonObject matchingRoute(const QJsonObject &library, const QString &criteria) {
  QVariantMap slotsByNode;
  auto expected = webGraph(criteria, {}, slotsByNode);
  for (const auto &value : library["templates"].toArray()) {
    const auto entry = value.toObject();
    const auto versions = entry["versions"].toArray();
    if (versions.isEmpty() || expected.isEmpty())
      continue;
    expected["name"] = entry["name"];
    if (versions.last().toObject()["graph"] == expected)
      return {{"intent", 0}, {"id", entry["id"]}, {"version", versions.size()}};
  }
  return {};
}
bool blank(const Project &p, const WorkspaceBinding &w) {
  QString error;
  if (resources::describe(p, w, false, {}, &error).isEmpty() ||
      !error.isEmpty())
    return false;
  const QSet<QString> allowed{
      "requirements",      "design", "design/brand", "design/illustrations",
      "design/prototypes", "src",    "docs",         "deliveries",
      "evidence"};
  QDirIterator entries(w.path,
                       QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden |
                           QDir::System,
                       QDirIterator::Subdirectories);
  while (entries.hasNext()) {
    const auto relative = QDir(w.path).relativeFilePath(entries.next());
    if (entries.fileInfo().isSymLink())
      return false;
    if (relative == ".pini" || relative.startsWith(".pini/"))
      continue;
    if (!entries.fileInfo().isDir() || !allowed.contains(relative))
      return false;
  }
  return true;
}
QVariantMap failed(const QString &why) {
  return {{"error", why.isEmpty()
                        ? QStringLiteral("未收到启动回执，请核对当前项目记录。")
                        : why}};
}
} // namespace

QVariantMap TeamRuntime::previewAutonomousProject(const QString &project,
                                                  const QString &input) {
  const auto goal = input.trimmed();
  if (!writable() || m_host.chat.previewMode() || goal.isEmpty() ||
      goal.size() > 1200 || goal.contains(QChar::Null))
    return failed(
        QStringLiteral("请在可写窗口提供 1 至 1200 字的本地网页需求。"));
  reload();
  if (!m_error.isEmpty())
    return failed(m_error);
  m_directory.reload();
  if (!m_directory.error().isEmpty())
    return failed(m_directory.error());
  QString error;
  const auto library = routes::load(&error);
  if (!error.isEmpty())
    return failed(error);
  const auto catalog = skills::load(&error);
  if (!error.isEmpty())
    return failed(error);
  const auto d = QJsonObject::fromVariantMap(m_directory.data());
  const auto config = routes::config(library, project);
  const auto criteria = acceptance(goal);
  auto route = matchingRoute(library, criteria);
  auto *projects = m_host.chat.projects();
  QString workspace, path;
  const bool create = project == ProjectCatalog::inboxId();
  if (!create) {
    const auto *p = projects->catalog.find(project);
    if (!p || p->kind() != ProjectKind::Normal)
      return failed(QStringLiteral("请选择本地普通项目。"));
    for (const auto &w : p->workspaces) {
      if (!projects->available(project, w.id))
        continue;
      if (!workspace.isEmpty())
        return failed(
            QStringLiteral("存在多个可用工作区，请从项目流程入口明确选择。"));
      workspace = w.id;
      path = w.path;
    }
    if (workspace.isEmpty())
      return failed(QStringLiteral("项目缺少可用的本地工作区。"));
  }
  const bool bound = !config["team"].toString().isEmpty() ||
                     !config["routes"].toArray().isEmpty();
  QJsonObject snapshot{
      {"project", project},         {"goal", goal},
      {"workspace", workspace},     {"path", path},
      {"config", config},           {"directory", digest(d)},
      {"catalog", digest(catalog)}, {"library", digest(library)}};
  if (bound) {
    const auto resolved =
        resolveRoute(project, config, routes::Default, &error);
    const auto graph = resolved["graph"].toObject();
    if (!error.isEmpty())
      return failed(error);
    if (routes::browserWorkspace(graph) != workspace ||
        !deliveryPlan::validate(graph).isEmpty())
      return failed(
          QStringLiteral("原绑定不适用本地网页交付，请核对流程和工作区。"));
    route = routes::selectedRoute(config, routes::Default);
    snapshot["graph"] = graph;
  } else {
    // 只在空白项目创建授权，不借自主入口重建已撤销或不完整的授权。
    for (const auto &v : d["bindings"].toArray())
      if (v.toObject()["projectId"] == project)
        return failed(QStringLiteral(
            "已有项目授权，请在团队管理核对原绑定，未新增权限。"));
    if (!create && (workflowGraph(project).value("revision", -1).toInt() != 0 ||
                    !blank(*projects->catalog.find(project),
                           *projects->catalog.workspace(project, workspace))))
      return failed(QStringLiteral("该目录或流程已有内容，请先核对项目绑定。"));
    for (const auto &v : d["endpoints"].toArray())
      if (v.toObject()["state"] != 1)
        return failed(QStringLiteral("本机执行端已停用，请先核对。"));
    for (const auto &role : roles) {
      const auto item = catalog["items"].toObject()[role.skill].toObject();
      if (!item.isEmpty() && item["text"] != role.instructions)
        return failed(QStringLiteral("已有不同版本的技能 %1，未覆盖原配置。")
                          .arg(role.skill));
    }
  }
  snapshot["route"] = route;
  QStringList skillNames;
  for (const auto &role : roles)
    skillNames << role.skill;
  const auto token = uuid();
  m_autonomousPreview = {{"token", token},
                         {"stamp", digest(snapshot)},
                         {"project", project},
                         {"goal", goal}};
  return QVariantMap{
      {"token", token},
      {"stamp", digest(snapshot)},
      {"workspace", workspace},
      {"path", path},
      {"route", route.toVariantMap()},
      {"bound", bound},
      {"create", create},
      {"skills", skillNames},
      {"criteria", criteria},
      {"team", find(d, "teams", config["team"].toString())["name"].toString()},
      {"flow",
       find(library, "templates", route["id"].toString())["name"].toString()}};
}

QVariantMap TeamRuntime::confirmAutonomousProject(const QString &token) {
  // 卡片只提交一次性随机令牌，目录、角色和权限从宿主重新计算，不采纳模型或 UI
  // 提供的授权字段。
  if (m_autonomousStarting || token.isEmpty() ||
      m_autonomousPreview["token"] != token)
    return failed(QStringLiteral("方案已过期，请核对项目和运行记录。"));
  m_autonomousStarting = true;
  const auto reset = qScopeGuard([this] { m_autonomousStarting = false; });
  const auto preview = m_autonomousPreview;
  const auto goal = preview["goal"].toString();
  auto project = preview["project"].toString();
  const auto plan = previewAutonomousProject(project, goal);
  m_autonomousPreview = {};
  if (plan.contains("error"))
    return plan;
  if (plan["stamp"].toString() != preview["stamp"].toString())
    return failed(QStringLiteral("团队、流程或技能已变化，请重新预览。"));
  QString error;
  auto workspace = plan["workspace"].toString();
  auto *projects = m_host.chat.projects();
  if (plan["create"].toBool()) {
    const auto count = projects->catalog.projects.size();
    projects->createProject(goal.simplified().left(32));
    if (projects->catalog.projects.size() != count + 1)
      return failed(QStringLiteral("项目创建失败，请检查本地工作区。"));
    const auto &created = projects->catalog.projects.last();
    if (created.workspaces.size() != 1 ||
        !blank(created, created.workspaces.first()))
      return failed(QStringLiteral("未找到唯一空白工作区，未授予权限。"));
    project = created.id;
    workspace = created.workspaces.first().id;
  }
  auto route = QJsonObject::fromVariantMap(plan["route"].toMap());
  if (!plan["bound"].toBool()) {
    auto catalog = skills::load(&error);
    if (!error.isEmpty())
      return failed(error);
    auto items = catalog["items"].toObject();
    auto directory = QJsonObject::fromVariantMap(m_directory.data());
    auto append = [&](const QString &collection, QJsonObject row) {
      auto rows = directory[collection].toArray();
      rows.append(row);
      directory[collection] = rows;
    };
    const auto team = uuid(), binding = uuid();
    const QString suffix = project.left(8);
    const QJsonArray scope{workspace};
    append("teams", {{"name", "网页交付组 · " + suffix},
                     {"organizationId", "local"},
                     {"id", team}});
    append("bindings", {{"name", "本项目交付"},
                        {"id", binding},
                        {"projectId", project},
                        {"workspaces", scope},
                        {"teamId", team},
                        {"state", 1},
                        {"capabilities", writeAccess}});
    const auto endpoints = directory["endpoints"].toArray();
    auto endpoint = endpoints.isEmpty()
                        ? QString{}
                        : endpoints.first().toObject()["id"].toString();
    if (endpoint.isEmpty()) {
      endpoint = uuid();
      append("endpoints", {{"name", "本机"},
                           {"id", endpoint},
                           {"instanceId", "local"},
                           {"capacity", 3},
                           {"state", 1}});
    }
    QStringList members;
    QList<QVariantMap> requests;
    for (int i = 0; i < roles.size(); ++i) {
      const auto &role = roles[i];
      const auto ref = skills::reference(role.skill, role.instructions, &error);
      if (!error.isEmpty())
        return failed(error);
      if (items.contains(role.skill) &&
          items[role.skill].toObject()["text"] != role.instructions)
        return failed(QStringLiteral("岗位技能已改变。"));
      if (!items.contains(role.skill))
        items[role.skill] = QJsonObject{{"text", role.instructions},
                                        {"source", int(skills::Custom)}};
      const auto position = uuid(), grade = uuid(), member = uuid(),
                 grant = uuid(), assignment = uuid();
      members << member;
      append("positions", {{"id", position},
                           {"name", role.name},
                           {"teamId", team},
                           {"skills", QJsonArray{ref}},
                           {"responsibility", role.instructions}});
      append("grades", {{"id", grade},
                        {"name", role.name + "专员"},
                        {"positionId", position},
                        {"skills", QJsonArray{}},
                        {"adapter", "codex"},
                        {"model", configuration::model()},
                        {"state", 1}});
      append("members", {{"id", member},
                         {"name", role.person},
                         {"positionId", position},
                         {"gradeId", grade},
                         {"teamId", team}});
      append("assignments", {{"id", assignment},
                             {"name", "本机" + role.name},
                             {"memberId", member},
                             {"endpointId", endpoint},
                             {"state", 1}});
      append("grants", {{"id", grant},
                        {"name", role.name + "授权"},
                        {"bindingId", binding},
                        {"gradeId", grade},
                        {"workspaces", scope},
                        {"capabilities", i == 0 ? writeAccess : readAccess},
                        {"state", 1}});
      requests.append(QVariantMap{{"assignment", assignment},
                                  {"grant", grant},
                                  {"workspace", workspace},
                                  {"profile", "system"}});
    }
    QVariantMap positions;
    const auto graph = webGraph(acceptance(goal), members, positions);
    const auto issues = validateWorkflowGraph(graph.toVariantMap());
    if (!issues.isEmpty())
      return failed(issues.join("\n"));
    if (items != catalog["items"].toObject()) {
      catalog["items"] = items;
      if (!skills::save(catalog, &error))
        return failed(error);
    }
    // 整组任职必须一次通过目录约束和修订检查。部分配置失败不启动图，不覆盖已有记录。
    if (!m_directory.installProjectTeam(directory, project, workspace, &error))
      return failed(error);
    for (const auto &request : requests) {
      if (bind(request).isEmpty())
        return failed(QStringLiteral("任职绑定未完成，项目与原配置已保留。") +
                      m_error);
    }
    if (route.isEmpty()) {
      const QJsonObject record{
          {"graph", graph},
          {"versions", QJsonArray{QJsonObject{{"graph", graph},
                                              {"state", 1},
                                              {"revision", 1},
                                              {"createdAt", now()}}}}};
      if (!saveWorkflowGraph(project, record.toVariantMap(), 0))
        return failed(m_error);
      error =
          shareWorkflow(project, 1, "离线网页交付 · " + suffix, 1, positions);
      if (!error.isEmpty())
        return failed(error);
      const auto library = routes::load(&error);
      route = matchingRoute(library, acceptance(goal));
      if (!error.isEmpty() || route.isEmpty())
        return failed(QStringLiteral("模板发布后未通过内容核对，未启动。") +
                      error);
    }
    const QJsonObject config{{"team", team}, {"routes", QJsonArray{route}}};
    error = bindProjectRoutes(project, 0, config.toVariantMap());
    if (!error.isEmpty())
      return failed(error);
  }
  const auto config = routes::config(routes::load(&error), project);
  if (!error.isEmpty() ||
      routes::selectedRoute(config, routes::Default) != route)
    return failed(QStringLiteral("默认流程变化，已停止启动。") + error);
  // 宿主原生启动会固化需求、授权及流程图。即使桌面断开，后续对账只读原批次。
  const QJsonObject request{{"project", project},
                            {"workspace", workspace},
                            {"goal", goal},
                            {"request", token},
                            {"template", route["id"]},
                            {"version", route["version"]},
                            {"revision", config["revision"]},
                            {"confirm", true}};
  auto result = startLocalWeb(request, &error);
  if (!error.isEmpty() || result.isEmpty())
    return failed(error);
  result["project"] = project;
  return result.toVariantMap();
}
} // namespace exagent::teams
