#include "configuration_proposal_store.h"
#include "plugins/team_directory/runtime_helpers.h"
#include <QDir>
#include <QFileInfo>
#include <QSaveFile>
namespace exagent::teams::proposal {
QString receiptPath(const QString &key) {
  return runtime_detail::rootPath() + "/configuration-proposals/" + key +
         ".json";
}
QJsonObject readReceipt(const QString &key, QString *error) {
  const auto path = receiptPath(key);
  QFile file(path);
  if (QFileInfo(QFileInfo(path).absolutePath()).isSymLink() ||
      QFileInfo(path).isSymLink()) {
    *error = QStringLiteral("方案记录路径无效。");
    return {};
  }
  if (!file.exists())
    return {};
  if (!file.open(QIODevice::ReadOnly) || file.size() > 2097152) {
    *error = QStringLiteral("方案记录无法读取。");
    return {};
  }
  QJsonParseError parse;
  const auto doc = QJsonDocument::fromJson(file.readAll(), &parse);
  const auto r = doc.object();
  if (parse.error != QJsonParseError::NoError || !doc.isObject() ||
      r.size() != 8 || r["source"] != key ||
      (r["state"] != 0 && r["state"] != 1) ||
      r["before"].toString().size() != 64 ||
      r["after"].toString().size() != 64 || !r["result"].isString() ||
      !r["name"].isString() || !r["at"].isString() || !r["rows"].isArray()) {
    *error = QStringLiteral("方案记录损坏，已停止自动重试。");
    return {};
  }
  return r;
}
bool writeReceipt(const QString &key, const QJsonObject &record,
                  QString *error) {
  const auto path = receiptPath(key), dir = QFileInfo(path).absolutePath();
  if (QFileInfo(dir).isSymLink() || !QDir().mkpath(dir) ||
      QFileInfo(path).isSymLink()) {
    *error = QStringLiteral("方案记录目录不可写。");
    return false;
  }
  QSaveFile file(path);
  file.setDirectWriteFallback(false);
  const auto bytes = QJsonDocument(record).toJson(QJsonDocument::Compact);
  if (!file.open(QIODevice::WriteOnly) ||
      !file.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner) ||
      file.write(bytes) != bytes.size() || !file.commit()) {
    *error = QStringLiteral("方案确认记录保存失败，请核对后重试。");
    return false;
  }
  return true;
}
} // namespace exagent::teams::proposal
