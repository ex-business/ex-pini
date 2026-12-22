#include "plugins/team_directory/runtime_helpers.h"
#include "runtime/workflow/graph_execution.h"
#include "plugins/team_directory/team_runtime.h"
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QSaveFile>
namespace exagent::teams {
using namespace runtime_detail;
namespace {
QString graphPath(const QString &project) {
  return rootPath() + "/graphs/" +
         QString::fromLatin1(QCryptographicHash::hash(
                                 project.toUtf8(), QCryptographicHash::Sha256)
                                 .toHex()) +
         ".json";
}
bool validGraph(const QJsonValue &value) {
  if (!value.isObject())
    return false;
  const auto graph = value.toObject();
  // 提醒与升级沿用人工参与协议的秒数范围，不改变审批条件。
  if (graph.contains("approvalTiming")) {
    const auto timing = graph["approvalTiming"].toObject();
    const int reminder = timing["remindSeconds"].toInt(-1);
    const int escalation = timing["escalateSeconds"].toInt(-1);
    if (timing.size() != 2 || reminder < 60 || reminder > 604800 ||
        escalation < 120 || escalation > 1209600 || escalation <= reminder)
      return false;
  }
  if (!graph["nodes"].isArray() || !graph["edges"].isArray())
    return false;
  const auto nodes = graph["nodes"].toArray(), edges = graph["edges"].toArray();
  if (nodes.isEmpty() || nodes.size() > 128 || edges.size() > 512)
    return false;
  QSet<QString> ids;
  for (const auto &value : nodes) {
    const auto n = value.toObject();
    const auto id = n["id"].toString();
    if (id.isEmpty() || id.size() > 100 || ids.contains(id) ||
        !n["name"].isString() || n["name"].toString().trimmed().isEmpty() ||
        n["name"].toString().size() > 160 || !n["employee"].isString())
      return false;
    const auto kind = n["kind"].toInt();
    if (!n["kind"].isDouble() || n["kind"].toDouble() != kind || kind < 1 ||
        kind > 6)
      return false;
    for (const auto &key : {"x", "y"})
      if (!n[key].isDouble() || n[key].toDouble() < 0 ||
          n[key].toDouble() > 10000)
        return false;
    if (n.contains("effort") && (kind != 1 || n["effort"].toInt(-1) < 0 || n["effort"].toInt() > 3))
      return false;
    const auto limit = n["limit"].toInt();
    if (!n["limit"].isDouble() || n["limit"].toDouble() != limit || limit < 1 ||
        limit > 100)
      return false;
    ids.insert(id);
  }
  QSet<QString> links;
  for (const auto &value : edges) {
    const auto e = value.toObject();
    const auto from = e["from"].toString(), to = e["to"].toString(),
               key = from + ":" + to;
    if (!ids.contains(from) || !ids.contains(to) || from == to ||
        links.contains(key) || !e["label"].isString() ||
        e["label"].toString().size() > 1024)
      return false;
    links.insert(key);
  }
  return true;
}
bool validGraphRecord(const QJsonObject &record) {
  if (!validGraph(record["graph"]) || !record["versions"].isArray() ||
      record["versions"].toArray().size() > 30)
    return false;
  int revision = 0;
  for (const auto &value : record["versions"].toArray()) {
    const auto v = value.toObject();
    if (v["revision"].toDouble() != ++revision || v["state"] != 1 ||
        !v["createdAt"].isString() ||
        !QDateTime::fromString(v["createdAt"].toString(), Qt::ISODateWithMs)
             .isValid() ||
        !validGraph(v["graph"]))
      return false;
  }
  return true;
}
} // namespace
bool validStoredWorkflowGraph(const QJsonObject &record){return validGraphRecord(record);}
QVariantMap TeamRuntime::workflowGraph(const QString &project) const {
  if (!m_host.chat.projects()->catalog.find(project))
    return {{"error", QStringLiteral("项目不存在。")}};
  QFile f(graphPath(project));
  if (!f.exists())
    return {{"revision", 0}};
  if (QFileInfo(f).isSymLink() || !f.open(QIODevice::ReadOnly) ||
      f.size() > 1024 * 1024)
    return {{"error", QStringLiteral("流程草稿无法读取。")}};
  QJsonParseError error;
  const auto doc = QJsonDocument::fromJson(f.readAll(), &error);
  if (error.error != QJsonParseError::NoError || !doc.isObject() ||
      !validGraphRecord(doc.object()))
    return {{"error", QStringLiteral("流程草稿格式错误。")}};
  return doc.object().toVariantMap();
}
bool TeamRuntime::saveWorkflowGraph(const QString &project,
                                    const QVariantMap &record,
                                    int expectedRevision) {
  // 设计草稿不写执行账本；仍遵循宿主写权限及项目修订冲突检查。
  if (!writable() || !m_host.chat.projects()->catalog.find(project)) {
    m_error = QStringLiteral("当前宿主不能修改此项目流程。");
    emit changed();
    return false;
  }
  const auto path = graphPath(project);
  const auto folder = QFileInfo(path).absolutePath();
  if (QFileInfo(folder).isSymLink() || !QDir().mkpath(folder)) {
    m_error = QStringLiteral("流程目录不可写。");
    emit changed();
    return false;
  }
  QLockFile lock(path + ".lock");
  if (!lock.tryLock(0)) {
    m_error = QStringLiteral("另一个窗口正在保存流程，请稍后重试。");
    emit changed();
    return false;
  }
  const auto previous = workflowGraph(project);
  if (previous.contains("error") ||
      previous.value("revision").toInt() != expectedRevision) {
    m_error = QStringLiteral("流程已更新，请重新打开后编辑。");
    emit changed();
    return false;
  }
  auto out = QJsonObject::fromVariantMap(record);
  const auto confirmation = out.take("skillReview").toObject();
  // 既有发布版本不可覆盖；每次保存最多追加一个独立快照。
  const auto before = QJsonArray::fromVariantList(
                 previous.value("versions").toList()),
             after = out["versions"].toArray();
  bool immutable =
      after.size() >= before.size() && after.size() <= before.size() + 1;
  for (qsizetype i = 0; immutable && i < before.size(); ++i)
    immutable = before[i] == after[i];
  if (!validGraphRecord(out) || !immutable) {
    m_error = QStringLiteral("流程结构无效或已发布版本被修改。");
    emit changed();
    return false;
  }
  if (!out.contains("draftSource") && previous.contains("draftSource"))
    out["draftSource"] = previous.value("draftSource").toInt();
  if (out.contains("draftSource") && (out["draftSource"].toInt(-1) < 0 ||
      out["draftSource"].toInt() > after.size())) {
    m_error = QStringLiteral("草稿来源版本无效。");
    emit changed();
    return false;
  }
  if (after.size() > before.size()) {
    const auto issues = orchestration::validateExecutionGraph(after.last().toObject()["graph"].toObject());
    if (!issues.isEmpty()) { m_error = issues.join('\n'); emit changed(); return false; }
    // 只接受由当前项目和来源重新解析的引用，不能从调用方直接写入技能正文或伪造快照。
    auto release = after.last().toObject();
    QVariantMap request{{"graph",release["graph"].toObject().toVariantMap()},
                        {"sourceVersion",confirmation.value("sourceVersion").toInt()},
                        {"choices",confirmation.value("choices").toObject().toVariantMap()}};
    const auto preview = workflowSkillReview(project, request);
    const auto errors = preview.value("errors").toStringList();
    if (preview.contains("error")) m_error = preview.value("error").toString();
    else if (!errors.isEmpty()) m_error = errors.join('\n');
    else if (preview.value("pending").toInt() || (!confirmation.isEmpty() &&
             confirmation != QJsonObject::fromVariantMap(preview.value("review").toMap())))
      m_error = QStringLiteral("技能差异尚未确认或预览已过期，请重新预览后逐项确认。");
    else m_error.clear();
    if (!m_error.isEmpty()) {
      emit changed();
      return false;
    }
    // 版本和技能选择共用下方同一个 QSaveFile，任一校验或落盘失败都不发布。
    release["skillPlan"] = QJsonObject::fromVariantMap(preview.value("plan").toMap());
    auto releases = after;
    releases[releases.size()-1] = release;
    out["versions"] = releases;
  }
  const auto nodes = out["graph"].toObject()["nodes"].toArray();
  const auto edges = out["graph"].toObject()["edges"].toArray();
  if (nodes.isEmpty() || nodes.size() > 128 || edges.size() > 512 ||
      out["versions"].toArray().size() > 30) {
    m_error = QStringLiteral("流程节点或版本数量超过限制。");
    emit changed();
    return false;
  }
  out["revision"] = expectedRevision + 1;
  const auto bytes = QJsonDocument(out).toJson();
  if (bytes.size() > 1024 * 1024 || QFileInfo(path).isSymLink()) {
    m_error = QStringLiteral("流程内容过大或路径无效。");
    emit changed();
    return false;
  }
  QSaveFile file(path);
  if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size() ||
      !file.commit()) {
    m_error = QStringLiteral("流程及技能绑定未就绪，保存失败，保留原版本和草稿。");
    emit changed();
    return false;
  }
  m_error.clear();
  emit changed();
  return true;
}
} // namespace exagent::teams
