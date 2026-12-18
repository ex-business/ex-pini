#include "chat_configuration.h"
#include "domain/ipc/protocol.h"
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QLockFile>
#include <QQmlEngine>
#include <QSaveFile>
#include <QSettings>
#include <QStandardPaths>
#include <QTimer>
namespace exagent {
namespace {
constexpr int MaxBytes = 262144;
bool valuesValid(const QJsonObject &values, bool project) {
  const QMap<QString, QPair<int, int>> ranges{{"textWidth", {480, 1100}},
                                              {"linePercent", {120, 200}},
                                              {"codeFontSize", {10, 22}},
                                              {"foldMode", {1, 2}},
                                              {"followMode", {1, 2}}};
  // 旧版四字段配置继续有效，新增字号缺省为13，不改写原文件。
  if (!project && (values.size()<4 || values.size()>5 || !values.contains("textWidth") || !values.contains("linePercent") || !values.contains("foldMode") || !values.contains("followMode")))
    return false;
  for (auto i = values.begin(); i != values.end(); ++i) {
    if (!ranges.contains(i.key()) ||
        (project && i.key() != "textWidth" && i.key() != "linePercent") ||
        !ipc::integer(i.value(), ranges[i.key()].first, ranges[i.key()].second))
      return false;
  }
  return true;
}
bool valid(const QJsonObject &data) {
  if (data.size() != 4 || data["version"] != 1 ||
      !ipc::integer(data["revision"], 0, 1000000000) ||
      !data["global"].isObject() ||
      !valuesValid(data["global"].toObject(), false) ||
      !data["projects"].isObject())
    return false;
  const auto projects = data["projects"].toObject();
  if (projects.size() > 512)
    return false;
  for (auto i = projects.begin(); i != projects.end(); ++i)
    if (!ipc::identifier(i.key()) || !i.value().isObject() ||
        !valuesValid(i.value().toObject(), true))
      return false;
  return true;
}
QJsonObject read(const QString &path) {
  QFile file(path);
  if (QFileInfo(path).isSymLink() || !file.open(QIODevice::ReadOnly))
    return {};
  auto bytes = file.read(MaxBytes + 1);
  if (bytes.size() > MaxBytes || file.error() != QFileDevice::NoError)
    return {};
  return QJsonDocument::fromJson(bytes).object();
}
bool write(const QString &path, const QJsonObject &data) {
  auto bytes = QJsonDocument(data).toJson();
  if (bytes.size() > MaxBytes || QFileInfo(path).isSymLink())
    return false;
  QSaveFile file(path);
  file.setDirectWriteFallback(false);
  return file.open(QIODevice::WriteOnly) &&
         file.setPermissions(QFile::ReadOwner | QFile::WriteOwner) &&
         file.write(bytes) == bytes.size() && file.commit();
}
} // namespace
QJsonObject ChatConfiguration::defaults() {
  return {{"textWidth", 760},
          {"linePercent", 150},
          {"codeFontSize", 13},
          // 新用户默认只看工具摘要；已有显示偏好仍按原配置读取。
          {"foldMode", 2},
          {"followMode", 1}};
}
ChatConfiguration *ChatConfiguration::instance() {
  static auto *service = new ChatConfiguration(QCoreApplication::instance());
  return service;
}
ChatConfiguration *ChatConfiguration::create(QQmlEngine *, QJSEngine *) {
  auto *service = instance();
  QQmlEngine::setObjectOwnership(service, QQmlEngine::CppOwnership);
  return service;
}
ChatConfiguration::ChatConfiguration(QObject *parent) : QObject(parent) {
  m_path = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) +
           "/configuration/chat-display.json";
  m_data = {{"version", 1},
            {"revision", 0},
            {"global", defaults()},
            {"projects", QJsonObject{}}};
  if (!QFile::exists(m_path)) {
    // 迁移保留原QSettings，失败可再次读取；不修改旧键或移除用户资料。
    QSettings legacy;
    auto values = defaults();
    for (const auto &key : values.keys()) {
      auto candidate = values;
      candidate[key] = QJsonValue::fromVariant(
          legacy.value("ChatDisplay/" + key, values[key].toVariant()));
      if (valuesValid(candidate, false))
        values = candidate;
    }
    m_data["global"] = values;
    if (QDir().mkpath(QFileInfo(m_path).absolutePath())) {
      QLockFile lock(m_path + ".lock");
      if (lock.tryLock(0) && !QFile::exists(m_path))
        write(m_path, m_data);
    }
  }
  reload();
  // 独立窗口/实例读取同一配置时重新计算生效值，写入仍须锁与修订号匹配。
  auto *timer = new QTimer(this);
  timer->setInterval(1000);
  connect(timer, &QTimer::timeout, this, &ChatConfiguration::reload);
  timer->start();
}
bool ChatConfiguration::failure(const QString &message) {
  m_error = message;
  emit changed();
  return false;
}
void ChatConfiguration::reload() {
  const auto data = read(m_path);
  if (!valid(data)) {
    m_valid = false;
    if (m_error.isEmpty())
      failure(
          QStringLiteral("聊天配置无法读取或格式损坏，已保留上次有效显示。"));
    return;
  }
  const bool recovered = !m_valid;
  m_valid = true;
  if (recovered)
    m_error.clear();
  if (data != m_data) {
    emit changing();
    m_data = data;
    emit changed();
  } else if (recovered)
    emit changed();
}
QVariantMap ChatConfiguration::snapshot(const QString &project) const {
  auto global = m_data["global"].toObject();
  if(!global.contains("codeFontSize"))global["codeFontSize"]=13;
  const auto overrides = m_data["projects"].toObject()[project].toObject();
  auto effective = global;
  for (auto i = overrides.begin(); i != overrides.end(); ++i)
    effective[i.key()] = i.value();
  return {{"defaults", defaults().toVariantMap()},
          {"writable", m_valid},
          {"global", global.toVariantMap()},
          {"overrides", overrides.toVariantMap()},
          {"effective", effective.toVariantMap()},
          {"revision", revision()}};
}
bool ChatConfiguration::save(QJsonObject next, int expected) {
  QLockFile lock(m_path + ".lock");
  if (!lock.tryLock(0))
    return failure(QStringLiteral("聊天配置正由其他窗口保存，请稍后重试。"));
  const auto disk = read(m_path);
  if (!m_valid || !valid(disk))
    return failure(QStringLiteral("聊天配置存储不可用，未覆盖原数据。"));
  if (expected != revision() || expected != disk["revision"].toInt() ||
      expected >= 1000000000)
    return failure(QStringLiteral("聊天配置已变化，请重新打开设置后修改。"));
  next["revision"] = expected + 1;
  if (!valid(next) || !write(m_path, next))
    return failure(QStringLiteral("聊天配置保存失败，原配置保留。"));
  emit changing();
  m_data = next;
  m_error.clear();
  emit changed();
  return true;
}
bool ChatConfiguration::apply(int scope, const QString &project,
                              const QVariantMap &values, int expected) {
  const auto input = QJsonObject::fromVariantMap(values);
  if ((scope != 1 && scope != 2) || (scope == 2 && !ipc::identifier(project)) ||
      !valuesValid(input, scope == 2))
    return failure(
        QStringLiteral("聊天配置包含未知字段、非法类型或越界数值。"));
  auto next = m_data;
  if (scope == 1)
    next["global"] = input;
  else {
    auto projects = next["projects"].toObject();
    if (input.isEmpty())
      projects.remove(project);
    else
      projects[project] = input;
    next["projects"] = projects;
  }
  return save(next, expected);
}
bool ChatConfiguration::removeProject(const QString &project, int expected) {
  if (!ipc::identifier(project))
    return failure(QStringLiteral("请选择有效项目。"));
  auto next = m_data;
  auto projects = next["projects"].toObject();
  projects.remove(project);
  next["projects"] = projects;
  return save(next, expected);
}
QVariantMap ChatConfiguration::previewImport(const QUrl &url) {
  if (!url.isLocalFile()) {
    failure(QStringLiteral("请选择本机 JSON 配置文件。"));
    return {};
  }
  auto data = read(url.toLocalFile());
  // 导入严格白名单，不接收任意层级、未知字段或敏感字段；先预览，调用方确认后才保存。
  if (data.size() != 4 || data["format"] != "ex-chat-display" ||
      data["version"] != 1 || !ipc::integer(data["scope"], 1, 2) ||
      !data["values"].isObject() ||
      !valuesValid(data["values"].toObject(), data["scope"] == 2)) {
    failure(
        QStringLiteral("导入配置无效：仅支持版本 1 的聊天显示白名单参数。"));
    return {};
  }
  // 旧全局导入显式补默认，预览、草稿与保存必须给出同一个结果。
  if(data["scope"]==1){auto values=data["values"].toObject();if(!values.contains("codeFontSize"))values["codeFontSize"]=13;data["values"]=values;}
  return data.toVariantMap();
}
bool ChatConfiguration::exportConfig(const QUrl &url, int scope,
                                     const QString &project) {
  if (!url.isLocalFile() || (scope != 1 && scope != 2) ||
      (scope == 2 && !ipc::identifier(project)))
    return failure(QStringLiteral("请选择有效的导出目标和作用域。"));
  const QFileInfo target(url.toLocalFile()), storage(m_path);
  // 导出包与内部存储格式不同，禁止覆盖自身配置（包括目录别名）。
  if (target.absoluteFilePath() == storage.absoluteFilePath() ||
      (!target.canonicalFilePath().isEmpty() &&
       target.canonicalFilePath() == storage.canonicalFilePath()))
    return failure(QStringLiteral("导出目标不能是应用内部配置文件。"));
  // 不导出项目ID、路径、会话或凭据，接收方明确选择目标项目。
  auto values = scope == 1 ? m_data["global"].toObject()
                           : m_data["projects"].toObject()[project].toObject();
  if (!write(url.toLocalFile(), {{"format", "ex-chat-display"},
                                 {"version", 1},
                                 {"scope", scope},
                                 {"values", values}}))
    return failure(QStringLiteral("导出配置失败，原文件保留。"));
  m_error.clear();
  emit changed();
  return true;
}
} // namespace exagent
