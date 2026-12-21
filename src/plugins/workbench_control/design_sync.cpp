#include "application/project/project_resource_manager.h"
#include "control_host.h"
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QTimer>

namespace exagent::control {
namespace {
QString digest(const QByteArray &bytes) {
  return QString::fromLatin1(
      QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex());
}
// 只允许已存在、同名、同内容的资源建立配对，禁止从项目文件中自动导入写入规则。
bool validPair(const QString &source, const QString &target) {
  static const QRegularExpression from(
      R"(\A(?:brand|docs|design/(?:brand|illustrations|prototypes))/[\p{L}\p{N}_-][\p{L}\p{N}_. -]{0,120}\.(?:png|svg|jpe?g|webp)\z)",
      QRegularExpression::CaseInsensitiveOption);
  const auto name = QFileInfo(source).fileName();
  return from.match(source).hasMatch() &&
         (target == "site/" + name || target == "deliveries/" + name);
}
QByteArray image(const QString &path) {
  constexpr int limit = 8 * 1024 * 1024;
  const QFileInfo info(path);
  QFile file(path);
  if (!info.isFile() || info.canonicalFilePath() != path || info.size() <= 0 ||
      info.size() > limit || !file.open(QIODevice::ReadOnly))
    return {};
  const auto bytes = file.read(limit + 1);
  if (bytes.size() != info.size() || file.error() != QFile::NoError ||
      QFileInfo(path).canonicalFilePath() != path)
    return {};
  return bytes;
}
class DesignSync final : public QObject {
  Host &host;
  QHash<QString, QString> observed, synchronized;
  QHash<QString, int> retryDelay;
  static QString stamp(const QString &path) {
    const QFileInfo info(path);
    return QString::number(info.size()) + ":" +
           QString::number(info.lastModified().toMSecsSinceEpoch()) + ":" +
           QString::number(info.metadataChangeTime().toMSecsSinceEpoch());
  }
  QTimer timer;
  QJsonObject pairs;
  const QString config =
      QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) +
      "/design-pairs.json";
  bool save(const QJsonObject &next) {
    QSaveFile out(config);
    const auto bytes = QJsonDocument(next).toJson();
    if (bytes.size() >= 65536 || !out.open(QIODevice::WriteOnly) ||
        out.write(bytes) != bytes.size() || !out.commit())
      return false;
    pairs = next;
    return true;
  }
  QString base(const QJsonObject &pair) const {
    auto *nav = host.chat.projects();
    const auto id = pair["project"].toString(),
               wid = pair["workspace"].toString();
    const auto *project = nav->catalog.find(id);
    const auto *w = nav->catalog.workspace(id, wid);
    if (!nav->writable() || !project || !w || !nav->available(id, wid) ||
        nav->organizingBusy(w->path) || id == ProjectCatalog::inboxId() ||
        project->kind() != ProjectKind::Normal)
      return {};
    const auto key = resources::directoryKey(w->path);
    if (key.isEmpty() || (!w->location.isEmpty() &&
                          key != w->location.value("identity").toString()))
      return {};
    QString error;
    const auto content =
        resources::describe(*project, *w, false, {}, &error)["resources"]
            .toObject()["content"]
            .toString();
    if (content.isEmpty() ||
        (pair.contains("content") && pair["content"] != content))
      return {};
    const auto root = content == "." ? w->path : w->path + "/" + content;
    if (pair.contains("hash") &&
        (pair["workspaceKey"] != key ||
         pair["rootKey"] != resources::directoryKey(root)))
      return {};
    return root;
  }
  void refresh() {
    if (pairs.isEmpty())
      return;
    QJsonObject next = pairs;

    for (auto it = pairs.begin(); it != pairs.end(); ++it) {
      auto pair = it.value().toObject();
      const auto src = pair["source"].toString(),
                 dst = pair["target"].toString();
      const auto *w = host.chat.projects()->catalog.workspace(
          pair["project"].toString(), pair["workspace"].toString());
      const auto content = pair["content"].toString();
      if (!w || w->state != WorkspaceState::Active || !validPair(src, dst) ||
          content.isEmpty() || content.contains('/') ||
          content.contains('\\') || content == "..")
        continue;
      const auto root = content == "." ? w->path : w->path + "/" + content;
      const auto from = root + "/" + src, to = root + "/" + dst;
      // 无界面宿主可能收不到文件事件。仅轮询已授权文件的时间和大小，变更稳定后才读内容。
      const auto fingerprint = stamp(from) + "|" + stamp(to);
      if (synchronized.value(it.key()) == fingerprint)
        continue;
      if (observed.value(it.key()) != fingerprint) {
        observed[it.key()] = fingerprint;
        retryDelay.remove(it.key());
        continue;
      }
      // 临时不可读或写入失败时，保留待同步状态，每十轮再检查一次。
      if (retryDelay.value(it.key()) > 0) {
        --retryDelay[it.key()];
        continue;
      }
      retryDelay[it.key()] = 9;
      if (base(pair) != root)
        continue;
      const auto data = image(from), copy = image(to);
      if (data.isEmpty() || copy.isEmpty())
        continue;
      const auto hash = digest(data);
      if (data != copy) {
        // 双向改动只提示冲突。保存前再次核对副本，避免覆盖用户单独编辑的交付文件。
        if (digest(copy) != pair["hash"].toString()) {
          synchronized[it.key()] = fingerprint;
          continue;
        }
        QSaveFile out(to);
        if (!out.open(QIODevice::WriteOnly) || out.write(data) != data.size() ||
            image(to) != copy || image(from) != data || base(pair) != root ||
            !out.commit())
          continue;
      }
      synchronized[it.key()] = fingerprint;
      pair["hash"] = hash;
      next[it.key()] = pair;
    }
    if (next != pairs && !save(next)) {
      synchronized.clear();
      qWarning("设计资源同步摘要保存失败，已保留上次记录");
    }
  }

public:
  explicit DesignSync(Host &h) : QObject(&h), host(h) {
    QFile file(config);
    if (file.open(QIODevice::ReadOnly) && file.size() < 65536)
      pairs = QJsonDocument::fromJson(file.read(65536)).object();
    if (pairs.size() > 32)
      pairs = {};
    timer.setInterval(1000);
    connect(&timer, &QTimer::timeout, this, &DesignSync::refresh);
    if (!pairs.isEmpty())
      timer.start();
  }
  QJsonObject command(const QJsonObject &p, QString *error) {
    const auto source = p["source"].toString(), target = p["target"].toString();
    const bool disabling = p["enabled"] == 0 && p["confirm"].toBool();
    const auto root = disabling ? QString{} : base(p);
    if ((!disabling && root.isEmpty()) || !validPair(source, target)) {
      *error = QStringLiteral("请核对项目、授权及同名设计文件路径。");
      return {};
    }
    const auto key =
        digest(QJsonDocument(QJsonArray{p["project"], p["workspace"], target})
                   .toJson());
    const auto configured = pairs.value(key).toObject();
    if (!configured.isEmpty() && (configured["source"] != source ||
                                  (!disabling && base(configured) != root))) {
      *error = QStringLiteral("原配对与当前目录不符，请先关闭原配对。");
      return {};
    }
    const auto data = disabling ? QByteArray{} : image(root + "/" + source);
    const auto copy = disabling ? QByteArray{} : image(root + "/" + target);
    if (p.contains("enabled")) {
      if (!p["confirm"].toBool() || !(p["enabled"] == 1 || p["enabled"] == 0)) {
        *error = QStringLiteral("请确认设计资源同步设置。");
        return {};
      }
      auto next = pairs;
      if (p["enabled"] == 0)
        next.remove(key);
      else {
        if (data.isEmpty() || data != copy ||
            (!pairs.contains(key) && pairs.size() >= 32)) {
          *error = QStringLiteral(
              "请先核对两份图片内容一致且不超过 8 MB，同步上限为 32 组。");
          return {};
        }
        auto pair = p;
        pair["content"] = QDir(host.chat.projects()
                                   ->catalog
                                   .workspace(p["project"].toString(),
                                              p["workspace"].toString())
                                   ->path)
                              .relativeFilePath(root);
        if (pair["content"].toString().isEmpty())
          pair["content"] = ".";
        pair["rootKey"] = resources::directoryKey(root);
        pair["workspaceKey"] = resources::directoryKey(
            host.chat.projects()
                ->catalog
                .workspace(p["project"].toString(), p["workspace"].toString())
                ->path);
        pair["hash"] = digest(data);
        if (pair["rootKey"].toString().isEmpty() || base(pair) != root) {
          *error = QStringLiteral("无法确认目录身份。");
          return {};
        }
        next[key] = pair;
      }
      if (!save(next)) {
        *error = QStringLiteral("设计同步设置未保存。");
        return {};
      }
      observed.remove(key);
      retryDelay.remove(key);
      synchronized.remove(key);
      if (pairs.isEmpty())
        timer.stop();
      else if (!timer.isActive())
        timer.start();
      refresh();
    }
    // 0 未启用、1 一致、2 待同步、3 副本冲突、4 文件不可读。
    const auto pair = pairs.value(key).toObject();
    const int state = pair.isEmpty()                            ? 0
                      : data.isEmpty() || copy.isEmpty()        ? 4
                      : data == copy                            ? 1
                      : digest(copy) == pair["hash"].toString() ? 2
                                                                : 3;
    return {
        {"state", state}, {"source", pair.value("source")}, {"target", target}};
  }
};
} // namespace
void registerDesignSync(Host &host) {
  auto *sync = new DesignSync(host);
  host.addTyped(
      "projects.design-status", "查看设计资源配对状态。",
      {{"project", "string"},
       {"workspace", "string"},
       {"source", "string"},
       {"target", "string"}},
      [sync](const QJsonObject &p, QString *e) { return sync->command(p, e); });
  host.addTyped(
      "projects.design-sync",
      "同名设计图片同步至 site 或 deliveries。enabled 为 1 开启、0 "
      "关闭，变更需 confirm。",
      {{"project", "string"},
       {"workspace", "string"},
       {"source", "string"},
       {"target", "string"},
       {"enabled", "integer"},
       {"confirm", "boolean"}},
      [sync](const QJsonObject &p, QString *e) { return sync->command(p, e); });
}
} // namespace exagent::control
