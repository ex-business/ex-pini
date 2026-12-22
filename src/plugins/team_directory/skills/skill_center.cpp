#include "plugins/team_directory/employees/employee_configuration_store.h"
#include "plugins/team_directory/projects/project_routes.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "skill_catalog.h"
#include "plugins/team_directory/team_runtime.h"

namespace exagent::teams {
using namespace runtime_detail;
namespace {
enum Operation { Browse = 0, Install = 1, Assign = 2, Unassign = 3 };
QVariantMap failure(const QString &message) { return {{"error", message}}; }
void nodes(QJsonArray &targets, const QString &project, const QString &label,
           int revision, const QJsonObject &graph,
           const QString &templateId = {}) {
  for (const auto &v : graph["nodes"].toArray()) {
    const auto n = v.toObject();
    if (n["kind"] != 1)
      continue;
    const auto id = skills::nodeKey(project + ":" + templateId, revision,
                                    n["id"].toString());
    targets.append(
        QJsonObject{{"id", id},{"project",project},{"version",revision},
                    {"node",n["id"]},{"template",templateId},
                    {"name", label + " · v" + QString::number(revision) +
                                 " · " + n["name"].toString()}});
  }
}
} // namespace
// 只提供本机桌面配置操作。安装接收经用户预览的纯文本，不允许模型提交任意文件路径或执行脚本。
QVariantMap TeamRuntime::skillCenter(const QVariantMap &request) {
  const auto p = QJsonObject::fromVariantMap(request);
  const int op = p["operation"].toInt(-1), scope = p["scope"].toInt();
  if (op < Browse || op > Unassign || scope < skills::Team ||
      scope > skills::Node)
    return failure(QStringLiteral("请选择有效操作和分配范围。"));
  if (op != Browse && (!writable() || p["confirm"] != true))
    return failure(QStringLiteral("请在可写窗口确认变更。"));
  QString error;
  auto catalog = skills::load(&error);
  if (!error.isEmpty())
    return failure(error);
  if (op != Browse && p["revision"] != catalog["revision"])
    return failure(QStringLiteral("技能已变化，请刷新后确认。"));
  const auto id = p["skill"].toString();
  auto installed = catalog["items"].toObject();
  auto items = m_host.invoke("skills.list", {}, &error)["items"].toArray();
  if (!error.isEmpty())
    return failure(error);
  QJsonObject selected;
  for (const auto &v : items)
    if (v.toObject()["id"] == id)
      selected = v.toObject();
  if (op == Install) {
    const auto body = p["text"].toString();
    const int source = p["source"].toInt();
    if (!skills::identifier(id) || !selected.isEmpty())
      return failure(QStringLiteral(
          "标识已存在或不合法，请使用字母、数字、短横线或下划线。"));
    if (source < skills::Local || source > skills::Custom ||
        body.trimmed().isEmpty() || body.toUtf8().size() > 65536 ||
        body.contains(QChar::Null))
      return failure(
          QStringLiteral("请选择来源并提供不超过 64 KiB 的技能正文。"));
    skills::reference(id, body, &error);
    if (!error.isEmpty())
      return failure(error);
    installed[id] = QJsonObject{{"source", source}, {"text", body}};
    catalog["items"] = installed;
    if (!skills::save(catalog, &error))
      return failure(error);
    emit changed();
    return {{"saved", true}};
  }
  if (selected.isEmpty() && !items.isEmpty() && op == Browse)
    selected = items.first().toObject();
  if (selected.isEmpty())
    return failure(QStringLiteral("找不到所选技能。"));
  const auto skill = selected["id"].toString();
  const auto body =
      m_host.invoke("skills.get", {{"skill", skill}}, &error)["text"]
          .toString();
  if (!error.isEmpty())
    return failure(error);
  const auto pin = skills::reference(skill, body, &error);
  if (!error.isEmpty())
    return failure(error);
  // 只从当前目录和已发布流程解析目标，不接受客户端传入的任意配置路径。
  m_directory.reload();
  if (!m_directory.error().isEmpty())
    return failure(m_directory.error());
  const auto directory = QJsonObject::fromVariantMap(m_directory.data());
  QJsonArray targets;
  if (scope <= skills::Employee) {
    const auto collection = scope == skills::Team       ? "teams"
                            : scope == skills::Position ? "positions"
                                                        : "members";
    for (const auto &v : directory[collection].toArray()) {
      const auto row = v.toObject();
      const auto team =
          find(directory, "teams", row["teamId"].toString())["name"].toString();
      targets.append(QJsonObject{
          {"id", row["id"]},
          {"name", team.isEmpty() ? row["name"].toString()
                                  : team + " · " + row["name"].toString()}});
    }
  } else {
    const auto store =
        scope == skills::Node ? routes::load(&error) : QJsonObject{};
    if (!error.isEmpty())
      return failure(error);
    QSet<QString> seen;
    for (const auto &value : m_host.chat.projects()->rows()) {
      const auto row = value.toMap();
      const auto project = row["project"].toString(),
                 label = row["title"].toString();
      if (row["kind"].toInt() != ProjectNavigator::ProjectRow ||
          project == "inbox" || seen.contains(project))
        continue;
      seen.insert(project);
      if (scope == skills::Project) {
        targets.append(QJsonObject{{"id", project}, {"name", label}});
        continue;
      }
      const auto saved = workflowGraph(project);
      if (saved.contains("error"))
        return failure(saved["error"].toString());
      int version = 0;
      for (const auto &v : saved["versions"].toList())
        nodes(targets, project, label, ++version,
              QJsonObject::fromVariantMap(v.toMap()["graph"].toMap()));
      QSet<QString> bound;
      for (const auto &r : routes::config(store, project)["routes"].toArray()) {
        const auto route = r.toObject();
        const auto key = route["id"].toString();
        const int rev = route["version"].toInt();
        const auto tag = key + ":" + QString::number(rev);
        if (bound.contains(tag))
          continue;
        bound.insert(tag);
        nodes(targets, project,
              label + " · " + find(store, "templates", key)["name"].toString(),
              rev, routes::version(store, key, rev)["graph"].toObject(), key);
      }
    }
  }
  QString target = p["target"].toString();
  if (target.isEmpty() && op == Browse && !targets.isEmpty())
    target = targets.first().toObject()["id"].toString();
  QJsonObject selectedTarget;
  for (const auto &v : targets)
    if (v.toObject()["id"] == target) selectedTarget = v.toObject();
  const bool found = !selectedTarget.isEmpty();
  if (!found && (op != Browse || !target.isEmpty()))
    return failure(QStringLiteral("分配对象已变化，请刷新。"));
  auto bindings = catalog["bindings"].toObject();
  auto key = scope == skills::Team      ? "team:" + target
             : scope == skills::Project ? "project:" + target
                                        : target;
  auto refs = bindings[key].toArray();
  EmployeeConfigurationStore personal(rootPath() + "/employee-configurations");
  QJsonObject record;
  int revision = directory["revision"].toInt();
  if (found && scope == skills::Position) {
    record = find(directory, "positions", target);
    refs = record["skills"].toArray();
  } else if (found && scope == skills::Employee) {
    record = personal.read(target, &error);
    if (!error.isEmpty())
      return failure(error);
    revision = record["revision"].toInt();
    refs = record["skills"].toArray();
  }
  QJsonArray next;
  bool assigned = false;
  for (const auto &v : refs) {
    if (v.toObject()["id"] == skill)
      assigned = true;
    else
      next.append(v);
  }
  // 节点直接分配可编辑。发布版只读，不能将“移除分配”误用为删除快照。
  bool inherited = false;
  QJsonArray sources;
  QString diagnostic;
  bool suggested = false;
  if (found && scope == skills::Node) {
    const auto project = selectedTarget["project"].toString();
    const auto version = selectedTarget["version"].toInt();
    const auto node = selectedTarget["node"].toString();
    const auto owner = selectedTarget["template"].toString();
    QJsonObject plan;
    if (owner.isEmpty()) {
      const auto saved = workflowGraph(project);
      const auto releases = QJsonArray::fromVariantList(saved.value("versions").toList());
      if (saved.contains("error") || version < 1 || version > releases.size())
        return failure(QStringLiteral("节点来源已变化，请刷新。"));
      plan = releases.at(version-1).toObject()["skillPlan"].toObject()["nodes"].toObject()[node].toObject();
    }
    // 即使任职暂时失效，也要保留直接绑定和发布版引用的可见性。
    const auto configured = skills::resolve(catalog,{},project,{},{},key,plan);
    for (const auto &entry : configured.rows) {
      if (entry.pin["id"] != skill) continue;
      if (entry.origin == skills::Origin::Published) inherited = true;
      auto row = entry.pin;
      row["scope"] = entry.label();
      row["mode"] = int(entry.mode);
      if (entry.conflict) row["reason"] = QStringLiteral("引用冲突");
      sources.append(row);
    }
    if (inherited && op == Assign)
      return failure(QStringLiteral("已由发布版本继承，请在新版本调整，不能重复分配。"));
    if (op == Browse) {
      const auto review = workflowSkillReview(project,{{"version",version},{"node",node},{"templateId",owner}});
      const auto rows = QJsonArray::fromVariantList(review.value("nodes").toList());
      const auto info = rows.isEmpty()?QJsonObject{}:rows.first().toObject();
      diagnostic = review.value("error",info["error"].toString()).toString();
      if (!info["rows"].toArray().isEmpty()) {
        sources = {};
        for (const auto &v : info["rows"].toArray())
          if (v.toObject()["id"] == skill) sources.append(v);
      }
      for (const auto &v : info["candidates"].toArray())
        if (v.toObject()["pin"].toObject()["id"] == skill) suggested = true;
    }
  }
  if (op == Browse)
    return {{"items", items.toVariantList()},
            {"skill", skill},
            {"text", body},
            {"version", pin["version"].toString()},
            {"targets", targets.toVariantList()},
            {"target", target},
            {"assigned", assigned || inherited},
            {"direct",assigned},{"inherited",inherited},{"skillSources",sources.toVariantList()},
            {"diagnostic",diagnostic},{"suggested",suggested},
            {"revision", catalog["revision"].toInt()},
            {"recordRevision", revision},
            {"digest", pin["digest"].toString()}};
  if (p["recordRevision"] != revision || pin["digest"] != p["digest"] ||
      assigned != (op == Unassign))
    return failure(QStringLiteral("技能或目标已变化，请刷新后重新确认。"));
  if (op == Assign) {
    next.append(pin);
    // 按执行时的字符口径校验整个分配范围。移除不依赖旧正文，超限后也能修复。
    const bool personalScope = scope == skills::Employee;
    qsizetype remaining = personalScope ? EmployeeConfigurationStore::SkillCharacterLimit : 65536;
    for (const auto &v : next) {
      const auto ref = v.toObject();
      const auto name = ref["id"].toString();
      auto text = installed.value(name).toObject()["text"].toString();
      if (text.isEmpty())
        text = m_host.invoke("skills.get", {{"skill", name}}, &error)["text"].toString();
      if (!error.isEmpty() || skills::reference(name, text, &error) != ref)
        return failure(QStringLiteral("技能 %1 无法在中心核对，请先在原工作区检查引用。").arg(name));
      remaining -= text.size();
      if (!personalScope)
        remaining -= QStringLiteral("\n\n已授权技能参考 %1\n").arg(name).size();
      if (remaining < 0)
        return failure(personalScope
          ? QStringLiteral("员工技能正文合计超过 16000 字，请减少技能后重新预览。")
          : QStringLiteral("技能引用合计超过64K字符，请减少技能后重新预览。"));
    }
  }
  // 职位和员工继续写入既有配置，避免两套资料互相覆盖；不得改动员工记忆。
  if (scope == skills::Position) {
    record["skills"] = next;
    if (!m_directory.put("positions", record.toVariantMap(), revision))
      return failure(m_directory.error());
  } else if (scope == skills::Employee) {
    record["skills"] = next;
    record["revision"] = revision + 1;
    if (!personal.save(target, revision, record, &error))
      return failure(error);
  } else {
    if (next.isEmpty())
      bindings.remove(key);
    else
      bindings[key] = next;
    catalog["bindings"] = bindings;
    if (!skills::save(catalog, &error))
      return failure(error);
  }
  emit changed();
  return {{"saved", true}};
}
} // namespace exagent::teams
