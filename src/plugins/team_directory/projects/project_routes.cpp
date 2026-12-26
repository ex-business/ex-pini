#include "project_orchestrator.h"
#include "project_routes.h"
#include "plugins/team_directory/configuration/configuration_defaults.h"
#include "domain/project/project_catalog.h"
#include "runtime/workflow/graph_execution.h"
#include "plugins/team_directory/runtime_helpers.h"
#include <QDir>
#include <QSaveFile>
namespace exagent::teams {
using namespace runtime_detail;
namespace routes {
static QString path() { return rootPath() + "/workflow-library.json"; }
constexpr int MaxBytes = 8 * 1024 * 1024;
QJsonObject load(QString *error) {
  QFile f(path());
  if (!QFileInfo(f).isSymLink() && !f.exists())
    return {{"schema", 1},
            {"templates", QJsonArray{}},
            {"projects", QJsonObject{}}};
  if (!QFileInfo(f).isSymLink() && f.open(QIODevice::ReadOnly) &&
      f.size() <= MaxBytes) {
    auto o = QJsonDocument::fromJson(f.readAll()).object();
    if (o["schema"] == 1 && o["templates"].isArray() &&
        o["projects"].isObject())
      return o;
  }
  *error = QStringLiteral("流程库无法读取，已停止写入。");
  return {};
}
static QString save(const QJsonObject &o) {
  QSaveFile f(path());
  const auto bytes = QJsonDocument(o).toJson(QJsonDocument::Compact);
  if (bytes.size() > MaxBytes || QFileInfo(path()).isSymLink() ||
      !f.open(QIODevice::WriteOnly) ||
      !f.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner) ||
      f.write(bytes) != bytes.size() || !f.commit())
    return QStringLiteral("流程库超过限制或无法保存。");
  return {};
}
QJsonObject config(const QJsonObject &store, const QString &project) {
  auto c = store["projects"].toObject()[project].toObject();
  return c.isEmpty() ? QJsonObject{{"revision", 0},
                                   {"team", ""},
                                   {"routes", QJsonArray{}}}
                     : c;
}
QJsonObject version(const QJsonObject &store, const QString &id, int n) {
  const auto a = find(store, "templates", id)["versions"].toArray();
  return n > 0 && n <= a.size() ? a[n - 1].toObject() : QJsonObject{};
}
QJsonArray catalog(const QJsonObject &store) {
  QJsonArray rows;
  for (auto v : store["templates"].toArray()) {
    auto t = v.toObject();
    auto a = t["versions"].toArray();
    if (a.isEmpty())
      continue;
    rows.append(QJsonObject{{"id", t["id"]},
                            {"name", t["name"]},
                            {"latest", a.size()},
                            {"roles", a.last().toObject()["roles"]}});
  }
  return rows;
}
QString validate(const QJsonObject &store, const QJsonObject &d,
                 const QString &project, const QJsonObject &c) {
  auto team = c["team"].toString();
  bool allowed = configuration::unbound(d, team);
  for (auto v : d["bindings"].toArray()) {
    auto b = v.toObject();
    if (b["teamId"] == team && b["projectId"] == project && b["state"] == 1)
      allowed = true;
  }
  if (c.size() != 2 || !c["team"].isString() || !c["routes"].isArray() ||
      (!team.isEmpty() && (!allowed || find(d, "teams", team).isEmpty())))
    return QStringLiteral("请选择已关联本项目的有效团队。");
  QSet<int> seen;
  QSet<QString> ids;
  for (auto v : c["routes"].toArray()) {
    auto r = v.toObject();
    int mode = r["intent"].toInt(-1);
    auto id = r["id"].toString();
    if (team.isEmpty() || r.size() != 3 || mode < Default || mode > Feature ||
        seen.contains(mode) || ids.contains(id) ||
        version(store, id, r["version"].toInt()).isEmpty())
      return QStringLiteral("流程重复、版本无效或未选择团队。");
    seen.insert(mode);
    ids.insert(id);
  }
  if (!seen.isEmpty() && !seen.contains(Default))
    return QStringLiteral("请先设置默认流程。");
  return {};
}
} // namespace routes
QVariantMap TeamRuntime::previewProjectBinding(const QString &project, int revision,
                                                const QJsonObject &config) {
  // 只读预检共用正式绑定与执行的校验，不发布、不写入，也不返回执行令牌。
  const auto context = projectRouting(project);
  if (context.contains("error")) return context;
  const auto before = QJsonObject::fromVariantMap(context["binding"].toMap());
  if (before["revision"] != revision)
    return {{"error", QStringLiteral("绑定已变化，请重新打开。")}};
  QString error;
  const auto store = routes::load(&error);
  if (error.isEmpty())
    error = routes::validate(store, QJsonObject::fromVariantMap(m_directory.data()), project, config);
  if (!error.isEmpty()) return {{"error", error}};
  reload();
  if (!m_error.isEmpty()) return {{"error", m_error}};
  auto proposed = config;
  proposed["revision"] = revision;
  QJsonArray checks;
  for (const auto &v : config["routes"].toArray()) {
    const auto intent = v.toObject()["intent"].toInt();
    QString issue;
    const auto check = resolveRoute(project, proposed, intent, &issue);
    checks.append(QJsonObject{{"intent", intent}, {"issue", issue},
                              {"assignments", check["assignments"].toString()}});
  }
  auto snapshot = QJsonObject::fromVariantMap(context);
  snapshot["binding"] = proposed;
  return QJsonObject{{"before", before}, {"config", config}, {"checks", checks},
                     {"issues", orchestrator::gaps(snapshot)}}.toVariantMap();
}

QString TeamRuntime::bindProjectRoutes(const QString &project, int revision,
                                       const QVariantMap &input) {
  if (!writable() || !m_host.chat.projects()->catalog.find(project) ||
      project == ProjectCatalog::inboxId() || !QDir().mkpath(rootPath()))
    return QStringLiteral("项目不可写。");
  m_directory.reload();
  if (!m_directory.error().isEmpty())
    return m_directory.error();
  QLockFile lock(routes::path() + ".lock");
  if (!lock.tryLock(0))
    return QStringLiteral("流程库正在更新。");
  QString error;
  auto store = routes::load(&error);
  if (!error.isEmpty())
    return error;
  auto c = QJsonObject::fromVariantMap(input);
  if (routes::config(store, project)["revision"] != revision)
    return QStringLiteral("绑定已变化，请重新打开。");
  error = routes::validate(
      store, QJsonObject::fromVariantMap(m_directory.data()), project, c);
  if (!error.isEmpty())
    return error;
  // 项目只保存引用和固定版本，不创建任职或项目授权。
  c["revision"] = revision + 1;
  auto projects = store["projects"].toObject();
  projects[project] = c;
  store["projects"] = projects;
  error = routes::save(store);
  // 持锁回读实际绑定及版本，避免把写入异常当作确认成功。失败时由调用方先对账。
  if (error.isEmpty()) {
    const auto persisted = routes::load(&error);
    if (error.isEmpty() && routes::config(persisted, project) != c)
      error = QStringLiteral("绑定已变化，请重新打开。");
  }
  lock.unlock();
  if (error.isEmpty()) {
    emit projectRoutesChanged();
    emit changed();
  }
  return error;
}
QString TeamRuntime::shareWorkflow(const QString &project, int number,
                                   const QString &name, int revision,
                                   const QVariantMap &roleMap) {
  auto source = workflowGraph(project);
  auto versions = source["versions"].toList();
  if (!writable() || number < 0 || number > versions.size() || revision < 1 ||
      revision != source["revision"].toInt() || !text(name, 80))
    return QStringLiteral(
        "请选择已保存的流程并填写名称，源流程更新后请重新打开。");
  auto graph = QJsonObject::fromVariantMap(
      (number ? versions[number - 1].toMap() : source)["graph"].toMap());
  auto issues = orchestration::validateDraftGraph(graph);
  if (!issues.isEmpty())
    return issues.join('\n');
  auto nodes = graph["nodes"].toArray();
  QJsonArray roles;
  // 显式分享才复制图；转换为职位槽，不携带原项目员工、会话或授权。
  for (int i = 0; i < nodes.size(); ++i) {
    auto original = nodes[i].toObject();
    QJsonObject n;
    // 仅复制流程协议的公开字段，防止编辑器扩展字段夹带工作区身份。
    for (const auto &key :
         {"id", "kind", "name", "x", "y", "limit", "join", "prompt", "purpose", "effort", "staffMode", "deliveryMode", "deliveryStage"})
      if (original.contains(key))
        n[key] = original[key];
    // 具名替补仅授权本项目，分享时不能扩大为任意同岗人员。
    if (original.contains("standbys")) n.remove("staffMode");
    if (n["kind"] == 1) {
      auto role = roleMap.value(n["id"].toString()).toString().trimmed();
      if (!text(role, 120))
        return QStringLiteral("请为每个员工节点指定职位。");
      n["role"] = role;
      if (!roles.contains(role))
        roles.append(role);
    }
    n["employee"] = "";
    nodes[i] = n;
  }
  if (roles.isEmpty())
    return QStringLiteral("模板至少需要一个员工节点。");
  QJsonArray edges;
  for (auto v : graph["edges"].toArray()) {
    auto e = v.toObject();
    edges.append(QJsonObject{
        {"from", e["from"]}, {"to", e["to"]}, {"label", e["label"]}});
  }
  graph = {{"version", 1},
           {"name", name.trimmed()},
           {"nodes", nodes},
           {"edges", edges}};
  QLockFile lock(routes::path() + ".lock");
  if (!lock.tryLock(0))
    return QStringLiteral("流程库正在更新。");
  QString error;
  auto store = routes::load(&error);
  if (!error.isEmpty())
    return error;
  auto list = store["templates"].toArray();
  int i = 0;
  for (; i < list.size(); ++i)
    if (list[i].toObject()["name"] == name.trimmed())
      break;
  QJsonObject t = i < list.size() ? list[i].toObject()
                                  : QJsonObject{{"id", uuid()},
                                                {"name", name.trimmed()},
                                                {"source", project}};
  auto a = t["versions"].toArray();
  if (t["source"] != project || a.size() >= 30 ||
      (i == list.size() && i >= 128))
    return QStringLiteral("名称已被其他项目使用或版本已满。");
  if (!a.isEmpty() && a.last().toObject()["graph"] == graph)
    return QStringLiteral("该版本已分享。");
  a.append(QJsonObject{
      {"sourceVersion", number}, {"graph", graph}, {"roles", roles}});
  t["versions"] = a;
  if (i == list.size())
    list.append(t);
  else
    list[i] = t;
  store["templates"] = list;
  error = routes::save(store);
  lock.unlock();
  if (error.isEmpty()) {
    emit projectRoutesChanged();
    emit changed();
  }
  return error;
}
} // namespace exagent::teams
