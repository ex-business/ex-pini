#include "plugins/team_directory/team_directory.h"
#include <QJsonArray>
#include <QSet>
namespace exagent::teams {
QVariantMap TeamDirectory::previewConversationChanges(
    const QString &team, const QVariantList &operations, int revision, bool allowCreate) const {
  auto reject = [](const QString &why) { return QVariantMap{{"error", why}}; };
  if (m_data.isEmpty() || revision != m_data["revision"].toInt(-1) ||
      operations.isEmpty() || operations.size() > 32)
    return reject(
        QStringLiteral("配置版本已变化或方案数量无效，请重新生成方案。"));
  auto next = m_data;
  auto find = [](const QJsonObject &data, const QString &collection,
                 const QString &id) {
    for (const auto &v : data[collection].toArray())
      if (v.toObject()["id"] == id)
        return v.toObject();
    return QJsonObject{};
  };
  // 仅项目助手可在同一版本内原子创建本地团队、职位、职级和员工。
  if (find(next, "teams", team).isEmpty()) {
    const auto first = operations.first().toMap();
    const auto record = first["record"].toMap();
    if (!allowCreate || first["collection"] != "teams" || record["id"] != team ||
        record["organizationId"] != "local")
      return reject(QStringLiteral("团队不存在。"));
  }
  const QMap<QString, QStringList> required{
      {"teams", {"id", "name", "organizationId"}},
      {"positions", {"id", "name", "teamId", "responsibility", "skills"}},
      {"grades",
       {"id", "name", "positionId", "adapter", "model", "skills", "state"}},
      {"members", {"id", "name", "teamId", "positionId", "gradeId"}}};
  QSet<QString> seen;
  for (const auto &v : operations) {
    const auto op = QJsonObject::fromVariantMap(v.toMap());
    const auto collection = op["collection"].toString();
    const auto row = op["record"].toObject();
    const auto id = row["id"].toString();
    if (op.size() != 2 || !op["record"].isObject() ||
        !QStringList{"teams", "positions", "grades", "members"}.contains(
            collection) ||
        id.isEmpty() || seen.contains(collection + ":" + id))
      return reject(QStringLiteral(
          "方案仅能调整团队、职位、职级和成员，不能修改授权或删除记录。"));
    if (row.size() != required[collection].size())
      return reject(
          QStringLiteral("方案必须包含完整记录，不能隐式删除配置字段。"));
    for (const auto &key : required[collection])
      if (!row.contains(key))
        return reject(QStringLiteral("方案缺少必需配置字段。"));
    seen.insert(collection + ":" + id);
    // 全部变更先在副本中组合，再验证引用；新职位、职级和成员可以一次原子应用。
    auto rows = next[collection].toArray();
    bool replaced = false;
    for (qsizetype i = 0; i < rows.size(); ++i)
      if (rows[i].toObject()["id"] == id) {
        rows[i] = row;
        replaced = true;
        break;
      }
    if (!replaced)
      rows.append(row);
    next[collection] = rows;
  }
  auto belongs = [&find, &team](const QJsonObject &data,
                                const QString &collection,
                                const QJsonObject &row) {
    if (row.isEmpty())
      return true;
    if (collection == "teams")
      return row["id"] == team;
    if (collection == "grades")
      return find(data, "positions", row["positionId"].toString())["teamId"] ==
             team;
    return row["teamId"] == team;
  };
  for (const auto &v : operations) {
    const auto op = v.toMap();
    const auto collection = op["collection"].toString();
    const auto row = QJsonObject::fromVariantMap(op["record"].toMap());
    if (!belongs(m_data, collection,
                 find(m_data, collection, row["id"].toString())) ||
        !belongs(next, collection, row))
      return reject(QStringLiteral("方案不能修改其他团队或移动任职归属。"));
    const auto old = find(m_data, collection, row["id"].toString());
    // 技能只允许重用本团队已有的精确版本摘要，模型文本不能导入任意执行资源。
    if (collection == "positions" || collection == "grades")
      for (const auto &skill : row["skills"].toArray()) {
        bool known = false;
        for (const auto &c :
             {QStringLiteral("positions"), QStringLiteral("grades")})
          for (const auto &item : m_data[c].toArray()) {
            const auto r = item.toObject();
            if (belongs(m_data, c, r) && r["skills"].toArray().contains(skill))
              known = true;
          }
        if (!known)
          return reject(QStringLiteral(
              "方案引用了未在本团队登记的技能，请先通过技能配置登记。"));
      }
    // 改变已有职位或职级归属会扩大已有授权的解释范围，必须仍走专业配置入口。
    if (!old.isEmpty() &&
        ((collection == "grades" && old["positionId"] != row["positionId"]) ||
         (collection == "members" && (old["positionId"] != row["positionId"] ||
                                      old["gradeId"] != row["gradeId"]))))
      return reject(
          QStringLiteral("既有成员和职级的任职归属不能通过方案移动。"));
  }
  next["revision"] = revision + 1;
  QString error;
  if (!validate(next, &error))
    return reject(error);
  // 只检查本方案影响的已发布任职，复用执行解析规则，避免技能分层组合后才发现冲突。
  for (const auto &value : next["members"].toArray()) {
    const auto member = value.toObject();
    const auto grade = find(next, "grades", member["gradeId"].toString());
    if (member["teamId"] != team || grade["state"] != 1 ||
        (!seen.contains("members:" + member["id"].toString()) &&
         !seen.contains("positions:" + member["positionId"].toString()) &&
         !seen.contains("grades:" + member["gradeId"].toString())))
      continue;
    const auto execution = previewExecutionSnapshot(next, member["id"].toString());
    if (!execution["ok"].toBool())
      return reject(execution["error"].toString());
  }
  return {{"data", next.toVariantMap()}};
}
bool TeamDirectory::applyConversationChanges(const QString &team,
                                             const QVariantList &operations,
                                             int revision, bool allowCreate) {
  if (!m_projects || !m_projects->writable()) {
    m_error = QStringLiteral("当前项目宿主只读，不能应用方案。");
    emit changed();
    return false;
  }
  reload();
  const auto preview = previewConversationChanges(team, operations, revision, allowCreate);
  if (preview.contains("error")) {
    m_error = preview["error"].toString();
    emit changed();
    return false;
  }
  const auto next = QJsonObject::fromVariantMap(preview["data"].toMap());
  if (!m_repository->save(next, revision, &m_error)) {
    emit changed();
    return false;
  }
  m_data = next;
  emit changed();
  return true;
}
} // namespace exagent::teams
