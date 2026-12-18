#include "channel_service.h"
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QMessageAuthenticationCode>
#include <QNetworkReply>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUrl>
#include <QUuid>
#include <algorithm>
#include <memory>
namespace exagent::bots {
namespace {
// 停用保留恢复能力，撤权是终态，旧入口和积压消息均不得重新启用。
enum ChannelState { Disabled = 0, Enabled = 1, Revoked = 2 };
QString uuid() { return QUuid::createUuid().toString(QUuid::WithoutBraces); }
QString digest(const QByteArray &b) {
  return QString::fromLatin1(
      QCryptographicHash::hash(b, QCryptographicHash::Sha256).toHex());
}
bool equal(const QByteArray &a, const QByteArray &b) {
  if (a.size() != b.size())
    return false;
  unsigned diff = 0;
  for (int i = 0; i < a.size(); ++i)
    diff |= unsigned(a[i] ^ b[i]);
  return diff == 0;
}
bool callback(const QString &v) {
  QUrl u(v);
  return v.size() <= 2048 && u.isValid() && !u.host().isEmpty() &&
         u.userInfo().isEmpty() && u.fragment().isEmpty() &&
         u.query().isEmpty() &&
         (u.scheme() == "https" ||
          (u.scheme() == "http" &&
           (u.host() == "127.0.0.1" || u.host() == "::1")));
}
// 仅选取当前渠道的元数据。旧记录无接收时间，按稳定 ID 排在有时间的记录之后。
QJsonObject activityPage(const QHash<QString, QJsonObject> &events,
                         const QJsonObject &params, QString *error) {
  QList<QPair<qint64, QString>> order;
  for (auto it = events.cbegin(); it != events.cend(); ++it) {
    if (it.value()["channel"] == params["channel"])
      order.append({it.value()["receivedAt"].toInteger(), it.key()});
  }
  std::sort(order.begin(), order.end(), std::greater<>());
  QJsonArray ids;
  for (const auto &entry : order)
    ids.append(QJsonObject{{"id", entry.second}});
  auto page = control::paginate(ids, params, error);
  if (!error->isEmpty())
    return {};
  QJsonArray items;
  for (const auto &entry : page["items"].toArray()) {
    const auto v = events.value(entry.toObject()["id"].toString());
    QJsonObject row;
    for (const auto key : {"id", "event", "receivedAt", "state", "delivery", "attempt"})
      row[key] = v[key];
    items.append(row);
  }
  page["items"] = items;
  return page;
}
QJsonObject publicChannel(QJsonObject o) {
  o.remove("keyFile");
  return o;
}
} // namespace
QJsonObject Channels::read(const QString &name) const {
  QFile f(m_root + '/' + name);
  QFileInfo info(f);
  if (info.isSymLink() || info.canonicalFilePath() != info.absoluteFilePath() ||
      info.size() > 512 * 1024 || !f.open(QIODevice::ReadOnly))
    return {};
  return QJsonDocument::fromJson(f.read(512 * 1024 + 1)).object();
}
bool Channels::write(const QString &name, const QJsonObject &o) {
  const auto directory = QFileInfo(m_root + '/' + name).absolutePath();
  if (!QDir().mkpath(directory) ||
      QFileInfo(directory).canonicalFilePath() != directory ||
      !QFile::setPermissions(directory, QFile::ReadOwner | QFile::WriteOwner |
                                            QFile::ExeOwner) ||
      QFileInfo(m_root + '/' + name).isSymLink())
    return false;
  const auto bytes = QJsonDocument(o).toJson(QJsonDocument::Compact);
  if (bytes.size() > 512 * 1024)
    return false;
  QSaveFile f(m_root + '/' + name);
  f.setDirectWriteFallback(false);
  return f.open(QIODevice::WriteOnly) &&
         f.setPermissions(QFile::ReadOwner | QFile::WriteOwner) &&
         f.write(bytes) == bytes.size() && f.commit();
}
QByteArray Channels::key(const QJsonObject &c) const {
  QFile f(c["keyFile"].toString());
  QFileInfo info(f);
  const auto exposed = QFile::ReadGroup | QFile::WriteGroup | QFile::ExeGroup |
                       QFile::ReadOther | QFile::WriteOther | QFile::ExeOther;
  if (!info.isAbsolute() || info.isSymLink() ||
      info.canonicalFilePath() != info.absoluteFilePath() || !info.isFile() ||
      (info.permissions() & exposed) || info.size() < 32 || info.size() > 256 ||
      !f.open(QIODevice::ReadOnly))
    return {};
  return f.read(257);
}
Channels::Channels(control::Host &host) : QObject(&host), m_host(host) {
  m_root = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) +
           "/bots/channels";
  if (QFileInfo::exists(m_root + "/config.json") ||
      QFileInfo(m_root + "/config.json").isSymLink())
    m_config = read("config.json");
  else
    m_config = {{"version", 1}, {"items", QJsonArray{}}};
  m_valid = m_config["version"] == 1 && m_config["items"].isArray() &&
            m_config["items"].toArray().size() <= 32;
  QSet<QString> ids;
  for (auto v : m_config["items"].toArray()) {
    auto c = v.toObject();
    auto id = c["id"].toString();
    if (QUuid(id).isNull() || ids.contains(id) ||
        QUuid(c["bot"].toString()).isNull() ||
        !ipc::integer(c["state"], Disabled, Revoked) ||
        !callback(c["callback"].toString()) || !c["identity"].isString() ||
        c["identity"].toString().isEmpty() || c["identity"].toString().size()>128 || !c["keyFile"].isString())
      m_valid = false;
    ids.insert(id);
  }
  const auto files =
      QDir(m_root + "/events").entryList({"*.json"}, QDir::Files, QDir::Name);
  if (files.size() > 4096)
    m_valid = false;
  for (const auto &file : files) {
    auto v = read("events/" + file);
    auto id = v["id"].toString();
    if (v["version"] != 1 || id + ".json" != file ||
        !QRegularExpression("^[a-f0-9]{64}$").match(id).hasMatch() ||
        !ids.contains(v["channel"].toString()) ||
        !ipc::integer(v["state"], 0, 5) || !ipc::integer(v["delivery"], 0, 4) ||
        !ipc::integer(v["attempt"], 0, 6) ||
        QUuid(v["deliveryId"].toString()).isNull() || !v["prompt"].isString() ||
        v["prompt"].toString().size() > 8192 || !v["nextAt"].isDouble()) {
      m_valid = false;
      continue;
    }
    QJsonObject channel;
    for (auto item : m_config["items"].toArray())
      if (item.toObject()["id"] == v["channel"])
        channel = item.toObject();
    const auto raw = QByteArray::fromBase64(v["rawBody"].toString().toLatin1());
    const auto original = QJsonDocument::fromJson(raw).object();
    QString lookup;
    const auto bot = m_host.invoke("bots.get", {{"id", v["bot"]}}, &lookup);
    const auto execution = v["execution"].toObject();
    bool linked = lookup.isEmpty() && v["bot"] == channel["bot"] &&
                  id == digest(v["channel"].toString().toUtf8() + '\n' +
                               v["event"].toString().toUtf8()) &&
                  digest(raw) == v["digest"] && raw.size() <= 32768 &&
                  original.size() == 2 &&
                  original["identity"] == channel["identity"] &&
                  original["text"] == v["prompt"];
    if (v["state"] == Executing || !execution.isEmpty()) {
      linked = linked &&
               bot["sessions"].toArray().contains(execution["session"]) &&
               (execution.contains("job")
                    ? !QUuid(execution["job"].toString()).isNull()
                    : !QUuid(execution["run"].toString()).isNull());
    }
    if (v["state"].toInt() < Finished && v["delivery"] != Awaiting) linked=false;
    if (v["state"].toInt() >= Finished && (!v["result"].isString() || v["result"].toString().size()>65536)) linked=false;
    if (!linked) {
      m_valid = false;
      continue;
    }
    // 已进入派发但未保存运行引用时不得自动重放；回调则使用原deliveryId重试。
    if (v["state"] == Dispatching) {
      v["state"] = Unknown;
      v["result"] = QStringLiteral("上次派发结果待核对，未重新执行。");
    }
    if (v["delivery"] == Delivering)
      v["delivery"] = v["attempt"].toInt() >= 6 ? Stopped : Retry;
    m_events[id] = v;
  }
  const QList<QPair<QString, QSet<QString>>> methods{
      {"channel-list", {}},
      {"channel-add", {"id", "name", "identity", "keyFile", "callback"}},
      {"channel-activity", {"channel", "limit", "after"}},
      {"channel-revoke", {"channel"}},
      {"channel-set", {"channel", "state"}},
      {"channel-start", {"address", "port", "certificate", "key"}},
      {"channel-stop", {}},
      {"channel-status", {}},
      {"channel-events", {"channel", "limit", "after"}},
      {"channel-retry", {"event"}}};
  for (auto m : methods)
    host.add("bots." + m.first, m.second,
             [this, a = m.first](const QJsonObject &p, QString *e) {
               return execute(a, p, e);
             });
  if (!m_valid)
    qWarning() << QStringLiteral(
        "Bot渠道恢复校验失败，已停止全部渠道调度，原数据保留。");
  m_server.handle = [this](const mobile::Request &r) { return receive(r); };
  m_timer.setInterval(500);
  connect(&m_timer, &QTimer::timeout, this, &Channels::pump);
  m_timer.start();
}
Channels::~Channels() {
  m_timer.stop();
  m_server.stop();
  for (auto r : m_network.findChildren<QNetworkReply *>()) {
    disconnect(r, nullptr, this, nullptr);
    r->abort();
  }
}
QJsonObject Channels::execute(const QString &a, const QJsonObject &p,
                              QString *e) {
  if (!m_valid) {
    *e = QStringLiteral("Bot渠道存储无效，已停止派发并保留原资料。");
    return {};
  }
  if (a == "channel-list") {
    QJsonArray out;
    for (auto v : m_config["items"].toArray())
      out.append(publicChannel(v.toObject()));
    return {{"items", out}};
  }
  if (a == "channel-status")
    return {{"origin", m_server.origin()},
            {"state", m_server.origin().isEmpty() ? 0 : 1}};
  if (a == "channel-start") {
    if (!ipc::integer(p["port"], 1, 65535)) {
      *e = QStringLiteral("渠道端口无效。");
      return {};
    }
    m_server.start(p["address"].toString(), p["port"].toInt(),
                   p["certificate"].toString(), p["key"].toString(), e);
    return {{"origin", m_server.origin()}};
  }
  if (a == "channel-stop") {
    m_server.stop();
    return {{"state", 0}};
  }
  if (a == "channel-activity") {
    for (const auto &item : m_config["items"].toArray()) {
      const auto c = item.toObject();
      if (c["id"] != p["channel"])
        continue;
      auto page = activityPage(m_events, p, e);
      if (!e->isEmpty())
        return {};
      page["channel"] = QJsonObject{{"id", c["id"]}, {"identity", c["identity"]},
                                    {"name", c["name"]}, {"state", c["state"]}};
      page["listening"] = m_server.origin().isEmpty() ? 0 : 1;
      return page;
    }
    *e = QStringLiteral("渠道操作或标识不存在。");
    return {};
  }
  if (a == "channel-events") {
    QJsonArray out;
    auto keys = m_events.keys();
    std::sort(keys.begin(), keys.end());
    for (auto k : keys) {
      auto v = m_events[k];
      if (v["channel"] != p["channel"])
        continue;
      v.remove("prompt");
      v.remove("result");
      v.remove("rawBody");
      out.append(v);
    }
    return control::paginate(out, p, e);
  }
  if (a == "channel-retry") {
    auto v = m_events.value(p["event"].toString());
    if (v.isEmpty() || v["delivery"] != Stopped) {
      *e = QStringLiteral("仅停止重试的回调可重新投递。");
      return {};
    }
    // 重发必须检查最新渠道授权，只重发原回调，不重建 Agent 任务。
    for (const auto &item : m_config["items"].toArray()) {
      const auto channel = item.toObject();
      if (channel["id"] == v["channel"] && channel["state"] == Revoked) {
        *e = QStringLiteral("此渠道已撤权，请创建新渠道。");
        return {};
      }
    }
    v["delivery"] = Retry;
    v["attempt"] = 0;
    v["nextAt"] = 0;
    if (!write("events/" + v["id"].toString() + ".json", v)) {
      *e = QStringLiteral("回调重试记录保存失败。");
      return {};
    }
    m_events[v["id"].toString()] = v;
    return {{"state", Retry}};
  }
  auto items = m_config["items"].toArray();
  if (a == "channel-add") {
    auto bot = m_host.invoke("bots.get", {{"id", p["id"]}}, e);
    if (!e->isEmpty())
      return {};
    QJsonObject c{{"id", uuid()},
                  {"bot", bot["id"]},
                  {"name", p["name"]},
                  {"identity", p["identity"]},
                  {"keyFile", p["keyFile"]},
                  {"callback", p["callback"]},
                  {"state", Disabled}};
    if (items.size() >= 32 || !p["name"].isString() ||
        p["name"].toString().trimmed().isEmpty() ||
        p["name"].toString().size() > 64 ||
        p["identity"].toString().isEmpty() ||
        p["identity"].toString().size() > 128 ||
        !callback(p["callback"].toString()) || key(c).isEmpty()) {
      *e = QStringLiteral("渠道名称、身份、回调地址或私有密钥文件无效。");
      return {};
    }
    items.append(c);
    auto next = m_config;
    next["items"] = items;
    if (!write("config.json", next)) {
      *e = QStringLiteral("渠道配置保存失败。");
      return {};
    }
    m_config = next;
    return publicChannel(c);
  }
  if (a == "channel-set" || a == "channel-revoke") {
    const bool revoke = a == "channel-revoke";
    if (!revoke && !ipc::integer(p["state"], Disabled, Enabled)) {
      *e = QStringLiteral("渠道状态无效。");
      return {};
    }
    for (int i = 0; i < items.size(); ++i) {
      auto c = items[i].toObject();
      if (c["id"] != p["channel"])
        continue;
      if (c["state"] == Revoked) {
        if (revoke)
          return publicChannel(c);
        *e = QStringLiteral("此渠道已撤权，请创建新渠道。");
        return {};
      }
      c["state"] = revoke ? int(Revoked) : p["state"].toInt();
      items[i] = c;
      auto next = m_config;
      next["items"] = items;
      if (!write("config.json", next)) {
        *e = QStringLiteral("渠道状态保存失败。");
        return {};
      }
      m_config = next;
      return publicChannel(c);
    }
  }
  *e = QStringLiteral("渠道操作或标识不存在。");
  return {};
}
mobile::Response Channels::receive(const mobile::Request &r) {
  const auto response = [](int status, QJsonObject o) {
    mobile::Response v;
    v.status = status;
    v.body = QJsonDocument(o).toJson(QJsonDocument::Compact);
    return v;
  };
  if (!m_valid)
    return response(503, {{"error", "storage_unavailable"}});
  if (r.method != "POST" || !r.path.startsWith("/bots/"))
    return response(404, {});
  auto channel = QString::fromUtf8(r.path.mid(6));
  QJsonObject c;
  for (auto v : m_config["items"].toArray())
    if (v.toObject()["id"] == channel)
      c = v.toObject();
  if (c.isEmpty() || c["state"] != Enabled)
    return response(403, {});
  auto secret = key(c);
  auto timestamp = r.headers.value("x-ex-timestamp"),
       event = r.headers.value("x-ex-event"),
       sig = r.headers.value("x-ex-signature");
  bool ok = false;
  auto stamp = timestamp.toLongLong(&ok);
  const auto now = QDateTime::currentSecsSinceEpoch();
  if (secret.isEmpty() || !QRegularExpression("^[A-Za-z0-9._:-]{1,128}$").match(QString::fromLatin1(event)).hasMatch() || !ok || stamp < now - 300 || stamp > now + 300 ||
      event.isEmpty() || event.size() > 128 || event.contains('\n') ||
      r.body.size() > 32768)
    return response(401, {});
  auto expected = QMessageAuthenticationCode::hash(
                      QByteArray("ex-bot-inbox-v1\n") + channel.toUtf8() +
                          '\n' + timestamp + '\n' + event + '\n' + r.body,
                      secret, QCryptographicHash::Sha256)
                      .toHex();
  if (!equal(sig, expected))
    return response(401, {});
  auto p = QJsonDocument::fromJson(r.body).object();
  if (p.size() != 2 || p["identity"] != c["identity"] ||
      !p["text"].isString() || p["text"].toString().trimmed().isEmpty() ||
      p["text"].toString().size() > 8192 ||
      p["text"].toString().contains(QChar::Null))
    return response(400, {});
  auto id = digest(channel.toUtf8() + '\n' + event);
  auto previous = m_events.value(id);
  if (!previous.isEmpty())
    return previous["digest"] == digest(r.body)
               ? response(200, {{"id", id}, {"state", previous["state"]}})
               : response(409, {{"error", "event_conflict"}});
  if (m_events.size() >= 4096)
    return response(429, {{"error", "inbox_full"}});
  QJsonObject record{{"version", 1}, {"id", id},
                     {"receivedAt", QDateTime::currentMSecsSinceEpoch()},
                     {"event", QString::fromUtf8(event)},
                     {"channel", channel},
                     {"bot", c["bot"]},
                     {"digest", digest(r.body)},
                     {"rawBody", QString::fromLatin1(r.body.toBase64())},
                     {"prompt", p["text"]},
                     {"state", Waiting},
                     {"delivery", Awaiting},
                     {"deliveryId", uuid()},
                     {"attempt", 0},
                     {"nextAt", 0}};
  if (!write("events/" + id + ".json", record))
    return response(503, {});
  m_events[id] = record;
  return response(202, {{"id", id}, {"state", Waiting}});
}
void Channels::pump() {
  if (!m_valid)
    return;
  auto keys = m_events.keys();
  std::sort(keys.begin(), keys.end());
  if (!keys.isEmpty())
    std::rotate(keys.begin(), keys.begin() + (m_cursor % keys.size()),
                keys.end());
  m_cursor = keys.isEmpty() ? 0 : (m_cursor + 64) % keys.size();
  int count = 0;
  for (auto id : keys) {
    if (++count > 64)
      break;
    auto v = m_events[id];
    int state = v["state"].toInt();
    QJsonObject c;
    for (auto item : m_config["items"].toArray())
      if (item.toObject()["id"] == v["channel"])
        c = item.toObject();
    if (c.isEmpty())
      continue;
    QString error;
    if (state == Waiting) {
      if (c["state"] != Enabled)
        continue;
      auto bot = m_host.invoke("bots.get", {{"id", v["bot"]}}, &error);
      if (!error.isEmpty() || bot["state"] != 1 || bot["running"] != 0)
        continue;
      v["state"] = Dispatching;
      if (!write("events/" + id + ".json", v)) {
        m_valid = false;
        return;
      }
      m_events[id] = v;
      auto run = m_host.invoke(
          "bots.send", {{"id", v["bot"]}, {"prompt", v["prompt"]}}, &error);
      if (!error.isEmpty()) {
        v["state"] = Unknown;
        v["result"] = error;
      } else {
        v["state"] = Executing;
        v["execution"] = run;
      }
    } else if (state == Executing) {
      auto run = v["execution"].toObject();
      QJsonObject result;
      if (run.contains("job")) {
        auto jobs = m_host.invoke("mesh.jobs", {}, &error);
        for (auto item : jobs["items"].toArray())
          if (item.toObject()["id"] == run["job"]) {
            result = item.toObject();
            if (result["owner"] != run["session"]) {
              m_valid = false;
              return;
            }
          }
      } else
        result = QJsonObject::fromVariantMap(
            m_host.chat.agent()->networkWorkerReport(run["session"].toString(),
                                                     run["run"].toString()));
      if (!error.isEmpty() || result.isEmpty())
        continue;
      auto bot = m_host.invoke("bots.get", {{"id", v["bot"]}}, &error);
      if (!error.isEmpty() ||
          !bot["sessions"].toArray().contains(run["session"])) {
        m_valid = false;
        return;
      }
      int outcome = result["state"].toInt();
      // 网络短暂中断的Uncertain仍会由mesh对账恢复，不能提前把空结果作为最终回复。
      if (outcome < 3 || (run.contains("job") && outcome == 5))
        continue;
      v["state"] = outcome == 3 ? Finished : outcome == 4 ? Rejected : Unknown;
      v["result"] = result["result"].toString();
      v["truncated"] = result["truncated"].toInt();
    }
    if (v != m_events[id]) {
      if (!write("events/" + id + ".json", v)) {
        m_valid = false;
        return;
      }
      m_events[id] = v;
    }
    if (v["state"].toInt() >= Finished && c["state"] == Enabled &&
        (v["delivery"] == Awaiting || v["delivery"] == Retry) &&
        v["nextAt"].toDouble() <= QDateTime::currentMSecsSinceEpoch() &&
        m_sending.size() < 4)
      deliver(v);
  }
}
void Channels::deliver(QJsonObject v) {
  const auto id = v["id"].toString();
  if (m_sending.contains(id))
    return;
  QJsonObject c;
  for (auto item : m_config["items"].toArray())
    if (item.toObject()["id"] == v["channel"])
      c = item.toObject();
  auto secret = key(c);
  if (secret.isEmpty())
    return;
  auto body = QJsonDocument(QJsonObject{{"event", v["event"]},
                                        {"deliveryId", v["deliveryId"]},
                                        {"state", v["state"]},
                                        {"text", v["result"]},
                                        {"truncated", v["truncated"].toInt()}})
                  .toJson(QJsonDocument::Compact);
  auto stamp = QByteArray::number(QDateTime::currentSecsSinceEpoch());
  auto event = v["deliveryId"].toString().toUtf8();
  QNetworkRequest req(QUrl(c["callback"].toString()));
  req.setTransferTimeout(5000);
  req.setAttribute(QNetworkRequest::RedirectPolicyAttribute,
                   QNetworkRequest::ManualRedirectPolicy);
  req.setHeader(QNetworkRequest::ContentTypeHeader, "application/json");
  req.setRawHeader("X-Ex-Channel", v["channel"].toString().toUtf8());
  req.setRawHeader("X-Ex-Timestamp", stamp);
  req.setRawHeader("X-Ex-Event", event);
  req.setRawHeader("X-Ex-Signature",
                   QMessageAuthenticationCode::hash(
                       QByteArray("ex-bot-reply-v1\n") +
                           v["channel"].toString().toUtf8() + '\n' + stamp +
                           '\n' + event + '\n' + body,
                       secret, QCryptographicHash::Sha256)
                       .toHex());
  v["delivery"] = Delivering;
  v["attempt"] = v["attempt"].toInt() + 1;
  if (!write("events/" + id + ".json", v)) {
    m_valid = false;
    return;
  }
  m_events[id] = v;
  m_sending.insert(id);
  auto reply = m_network.post(req, body);
  auto size = std::make_shared<qint64>(0);
  connect(reply, &QNetworkReply::readyRead, this, [reply, size] {
    *size += reply->readAll().size();
    if (*size > 65536)
      reply->abort();
  });
  connect(reply, &QNetworkReply::finished, this, [this, reply, id, size] {
    auto v = m_events.value(id);
    const auto status =
        reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    *size += reply->readAll().size();
    bool ok = reply->error() == QNetworkReply::NoError && status >= 200 &&
              status < 300 && *size <= 65536;
    v["delivery"] = ok                          ? Delivered
                    : v["attempt"].toInt() >= 6 ? Stopped
                                                : Retry;
    v["nextAt"] =
        double(QDateTime::currentMSecsSinceEpoch() +
               qMin(60000, 1000 * (1 << qMin(6, v["attempt"].toInt()))));
    if (!write("events/" + id + ".json", v))
      m_valid = false;
    else
      m_events[id] = v;
    m_sending.remove(id);
    reply->deleteLater();
  });
}
} // namespace exagent::bots
