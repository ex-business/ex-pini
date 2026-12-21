#include "skill_catalog.h"
#include <QDir>
#include <QFileInfo>
#include <QJsonDocument>
#include <QLockFile>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QStandardPaths>

namespace exagent::teams::skills {
namespace {
constexpr int Limit = 4 * 1024 * 1024;
QString fileName() {
  return QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) +
         "/skill-center.json";
}
bool valid(const QJsonObject &d) {
  if (d["schema"] != 1 || d["revision"].toInt(-1) < 0 ||
      !d["items"].isObject() || !d["bindings"].isObject())
    return false;
  const auto items = d["items"].toObject(), bindings = d["bindings"].toObject();
  if (items.size() > 96 || bindings.size() > 1024)
    return false;
  for (auto it = items.begin(); it != items.end(); ++it) {
    const auto item = it.value().toObject();
    const int source = item["source"].toInt();
    const auto body = item["text"].toString();
    if (!identifier(it.key()) || source < Local || source > Custom ||
        body.trimmed().isEmpty() || body.contains(QChar::Null) ||
        body.toUtf8().size() > 65536)
      return false;
  }
  for (const auto &v : bindings)
    if (!v.isArray() || !validPins(v.toArray()))
      return false;
  return true;
}
} // namespace
QJsonObject load(QString *error) {
  QFile f(fileName());
  if (!QFileInfo(f).isSymLink()) {
    if (!f.exists())
      return {{"schema", 1},
              {"revision", 0},
              {"items", QJsonObject{}},
              {"bindings", QJsonObject{}}};
    if (f.open(QIODevice::ReadOnly) && f.size() <= Limit) {
      const auto d = QJsonDocument::fromJson(f.read(Limit + 1)).object();
      if (f.error() == QFile::NoError && valid(d))
        return d;
    }
  }
  *error = QStringLiteral("技能中心无法读取，请检查文件格式和权限。");
  return {};
}
bool save(QJsonObject d, QString *error) {
  // 实例独立存储；锁内重新核对版本，拒绝过期窗口覆盖新分配。
  QLockFile lock(fileName() + ".lock");
  if (!lock.tryLock(0)) {
    *error = QStringLiteral("技能配置正在更新。");
    return false;
  }
  const auto old = load(error);
  if (old.isEmpty())
    return false;
  if (old["revision"] != d["revision"]) {
    *error = QStringLiteral("技能配置已变化，请刷新后确认。");
    return false;
  }
  d["revision"] = d["revision"].toInt() + 1;
  const auto bytes = QJsonDocument(d).toJson(QJsonDocument::Compact);
  QSaveFile file(fileName());
  if (!valid(d) || bytes.size() > Limit || !file.open(QIODevice::WriteOnly) ||
      !file.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner) ||
      file.write(bytes) != bytes.size() || !file.commit()) {
    *error = QStringLiteral("技能配置无效、容量已满或保存失败。");
    return false;
  }
  return true;
}
QString nodeKey(const QString &project, int version, const QString &id) {
  return "node:" + project + ":" + QString::number(version) + ":" + id;
}
QJsonArray applicable(const QJsonObject &catalog, const QString &team,
                      const QString &project, const QString &node,
                      QString *error) {
  // 相同技能只注入一次；不同内容不得静默覆盖。
  const auto refs = catalog["bindings"].toObject();
  QJsonObject byId;
  QJsonArray out;
  for (const auto &key :
       QStringList{"team:" + team, "project:" + project, node}) {
    if (key.isEmpty())
      continue;
    for (const auto &v : refs[key].toArray()) {
      const auto id = v.toObject()["id"].toString();
      if (byId.contains(id)) {
        if (byId[id] != v) {
          *error = QStringLiteral("技能引用冲突：%1").arg(id);
          return {};
        }
        continue;
      }
      byId[id] = v;
      out.append(v);
    }
  }
  if (!validPins(out))
    *error = QStringLiteral("任务技能引用无效或超过上限。");
  return out;
}
} // namespace exagent::teams::skills

#include <QCryptographicHash>
QJsonObject exagent::teams::skills::reference(const QString &id,
                                              const QString &body,
                                              QString *error) {
  const auto actual = QString::fromLatin1(
      QCryptographicHash::hash(body.toUtf8(), QCryptographicHash::Sha256)
          .toHex());
  // 技能引用是固定内容摘要；无版本元数据的原有技能采用版本
  // 1，不默默使用改动后的正文。
  QString installedVersion = "1";
  if (body.startsWith("---\n") || body.startsWith("---\r\n")) {
    const QRegularExpression separator(R"(^---[ \t]*\r?$)",
                                       QRegularExpression::MultilineOption);
    const auto end = separator.match(body, 4);
    if (!end.hasMatch()) {
      *error = QStringLiteral("技能 %1 的元数据没有完整结束分隔行。").arg(id);
      return {};
    }
    const auto metadata = body.mid(4, end.capturedStart() - 4);
    const QRegularExpression versionLine(R"(^version:[^\r\n]*\r?$)",
                                         QRegularExpression::MultilineOption);
    auto versions = versionLine.globalMatch(metadata);
    QString versionText;
    if (versions.hasNext())
      versionText = versions.next().captured();
    if (versions.hasNext()) {
      *error = QStringLiteral("技能 %1 包含重复版本声明。").arg(id);
      return {};
    }
    if (!versionText.isEmpty()) {
      const QRegularExpression value(
          R"re(^version:[ \t]*(?:"([A-Za-z0-9][A-Za-z0-9._+\-]{0,127})"|'([A-Za-z0-9][A-Za-z0-9._+\-]{0,127})'|([A-Za-z0-9][A-Za-z0-9._+\-]{0,127}))[ \t]*(?:#.*)?\r?$)re");
      const auto match = value.match(versionText);
      if (!match.hasMatch()) {
        *error = QStringLiteral("技能 %1 的版本声明格式无效。").arg(id);
        return {};
      }
      for (int i = 1; i <= 3; ++i)
        if (!match.captured(i).isEmpty())
          installedVersion = match.captured(i);
    }
  }
  return {{"id", id}, {"version", installedVersion}, {"digest", actual}};
}
