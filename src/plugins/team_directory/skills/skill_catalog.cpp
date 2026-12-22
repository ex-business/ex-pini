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
QString Binding::label() const {
  switch (origin) {
  case Origin::Employee: return QStringLiteral("个人");
  case Origin::Position: return QStringLiteral("岗位及职级");
  case Origin::Team: return QStringLiteral("团队");
  case Origin::Project: return QStringLiteral("项目");
  case Origin::Direct: return QStringLiteral("节点直接分配");
  case Origin::Published: return QStringLiteral("版本继承");
  }
  return {};
}

// 各入口共用分层和去重顺序。引用只携带元数据，正文校验仍需使用实际工作区。
Resolution resolve(const QJsonObject &catalog, const QString &team,
                   const QString &project, const QJsonArray &employee,
                   const QJsonArray &position, const QString &node,
                   const QJsonObject &plan) {
  const auto refs = catalog["bindings"].toObject();
  Resolution result;
  QJsonObject seen;
  auto add = [&](Origin origin, const QJsonArray &pins,
                 Requirement mode = Requirement::Required) {
    for (const auto &v : pins) {
      const auto pin = v.toObject();
      const auto id = pin["id"].toString();
      const bool known = seen.contains(id);
      result.rows.append(Binding{origin, mode, pin, known && seen.value(id) == v,
                                 known && seen.value(id) != v});
      if (!known) {
        result.ids.append(id);
        seen[id] = v;
      }
    }
  };
  add(Origin::Employee, employee);
  add(Origin::Position, position);
  if (!team.isEmpty()) add(Origin::Team, refs["team:" + team].toArray());
  if (!project.isEmpty()) add(Origin::Project, refs["project:" + project].toArray());
  if (!node.isEmpty()) {
    add(Origin::Direct, refs[node].toArray());
    add(Origin::Published, plan["required"].toArray());
    add(Origin::Published, plan["optional"].toArray(), Requirement::Optional);
  }
  return result;
}

// 会话与项目目录只共享配置引用；不把正文、摘要或私有记忆放进模型输入。
QJsonArray Resolution::references() const {
  QJsonArray out;
  for (const auto &entry : rows) {
    if (entry.duplicate) continue;
    out.append(QJsonObject{{"id", entry.pin["id"]}, {"version", entry.pin["version"]},
                           {"scope",entry.label()}, {"mode",int(entry.mode)},
                           {"conflict",entry.conflict ? 1 : 0}});
  }
  return out;
}

QJsonArray applicable(const QJsonObject &catalog, const QString &team,
                      const QString &project, const QString &node,
                      QString *error) {
  const auto result = resolve(catalog, team, project, {}, {}, node);
  QJsonArray out;
  for (const auto &entry : result.rows) {
    if (entry.conflict) {
      *error = QStringLiteral("技能引用冲突：%1").arg(entry.pin["id"].toString());
      return {};
    }
    if (!entry.duplicate) out.append(entry.pin);
  }
  if (!validPins(out)) *error = QStringLiteral("任务技能引用无效或超过上限。");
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
