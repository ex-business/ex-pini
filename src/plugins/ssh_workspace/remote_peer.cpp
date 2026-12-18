#include "remote_peer.h"
#include "plugins/session_sharing/shared_content.h"
#include <QCryptographicHash>
#include <QDir>
#include <QFileInfo>
#include <QJsonDocument>
#include <QRandomGenerator>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUuid>
namespace exagent::ssh {
namespace {
QString uuid() { return QUuid::createUuid().toString(QUuid::WithoutBraces); }
QString hash(const QByteArray &b) {
  return QString::fromLatin1(
      QCryptographicHash::hash(b, QCryptographicHash::Sha256).toHex());
}
bool same(const QByteArray &a, const QByteArray &b) {
  if (a.size() != b.size())
    return false;
  unsigned d = 0;
  for (int i = 0; i < a.size(); ++i)
    d |= unsigned(a[i] ^ b[i]);
  return d == 0;
}
} // namespace
RemotePeer::RemotePeer(control::Host &host) : QObject(&host), m_host(host) {
  m_path = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) +
           "/ssh/peers.json";
  m_data = {
      {"version", 1}, {"grants", QJsonArray{}}, {"requests", QJsonObject{}}};
  QFile file(m_path);
  if (file.exists() || QFileInfo(file).isSymLink()) {
    if (QFileInfo(file).isSymLink() || !file.open(QIODevice::ReadOnly) ||
        file.size() > 4 * 1024 * 1024)
      m_valid = false;
    else {
      m_data = QJsonDocument::fromJson(file.readAll()).object();
      m_valid = m_data["version"] == 1 && m_data["grants"].isArray() &&
                m_data["requests"].isObject();
    }
  }
  const QRegularExpression hex("^[0-9a-f]{64}$");
  QSet<QString> grants;
  if (m_data["grants"].toArray().size() > 128 ||
      m_data["requests"].toObject().size() > 4096)
    m_valid = false;
  for (auto v : m_data["grants"].toArray()) {
    auto g = v.toObject();
    auto id = g["id"].toString();
    if (QUuid(id).isNull() || grants.contains(id) ||
        QUuid(g["session"].toString()).isNull() ||
        !hex.match(g["secret"].toString()).hasMatch() ||
        !ipc::integer(g["state"], 0, 1))
      m_valid = false;
    grants.insert(id);
  }
  const auto requests = m_data["requests"].toObject();
  for (auto i = requests.begin(); i != requests.end(); ++i) {
    const auto row = i.value().toObject();
    if (QUuid(i.key()).isNull() ||
        !hex.match(row["digest"].toString()).hasMatch() ||
        QUuid(row["session"].toString()).isNull() ||
        !ipc::integer(row["state"], 0, 2))
      m_valid = false;
  }
  host.add("ssh.peer",
           {"action", "expected", "session", "grant", "secret", "request",
            "prompt", "run", "token", "allow", "before", "message", "revision",
            "offset"},
           [this](const QJsonObject &p, QString *e) { return execute(p, e); });
}
bool RemotePeer::save(const QJsonObject &data, QString *e) {
  const auto bytes = QJsonDocument(data).toJson(QJsonDocument::Compact);
  if (!m_valid || bytes.size() > 4 * 1024 * 1024 ||
      QFileInfo(m_path).isSymLink() ||
      QFileInfo(QFileInfo(m_path).absolutePath()).isSymLink() ||
      !QDir().mkpath(QFileInfo(m_path).absolutePath())) {
    *e = QStringLiteral("服务器配对存储不可写。");
    return false;
  }
  if (!QFile::setPermissions(QFileInfo(m_path).absolutePath(),
                             QFile::ReadOwner | QFile::WriteOwner |
                                 QFile::ExeOwner)) {
    *e = QStringLiteral("配对目录权限无法设置。");
    return false;
  }
  QSaveFile f(m_path);
  f.setDirectWriteFallback(false);
  if (!f.open(QIODevice::WriteOnly) ||
      !f.setPermissions(QFile::ReadOwner | QFile::WriteOwner) ||
      f.write(bytes) != bytes.size() || !f.commit()) {
    *e = QStringLiteral("服务器配对保存失败，未执行操作。");
    return false;
  }
  m_data = data;
  return true;
}
QJsonObject RemotePeer::execute(const QJsonObject &p, QString *e) {
  if (!m_valid) {
    *e = QStringLiteral("服务器配对记录损坏，已停止远程接入。");
    return {};
  }
  auto action = p["action"].toString();
  const auto server = m_host.chat.agent()->workerHost();
  if (action == "probe")
    return {{"server", server}, {"version", 1}};
  if (action == "pair") {
    if (p["expected"] != server || QUuid(p["session"].toString()).isNull() ||
        m_data["grants"].toArray().size() >= 128 ||
        !m_host.chat.transfer()->canRead(p["session"].toString())) {
      *e = QStringLiteral("服务器身份不匹配或配对容量已满。");
      return {};
    }
    m_host.chat.conversationInfo(p["session"].toString(), e);
    if (!e->isEmpty())
      return {};
    QString secret;
    for (int i = 0; i < 8; ++i)
      secret += QString::number(QRandomGenerator::system()->generate(), 16)
                    .rightJustified(8, '0');
    QJsonObject grant{{"id", uuid()},
                      {"server", server},
                      {"session", p["session"]},
                      {"secret", secret},
                      {"state", 1}};
    auto next = m_data;
    auto grants = next["grants"].toArray();
    grants.append(grant);
    next["grants"] = grants;
    return save(next, e) ? grant : QJsonObject{};
  }
  auto grants = m_data["grants"].toArray();
  int index = -1;
  for (int i = 0; i < grants.size(); ++i)
    if (grants[i].toObject()["id"] == p["grant"])
      index = i;
  auto grant = index < 0 ? QJsonObject{} : grants[index].toObject();
  if (grant.isEmpty() || grant["state"] != 1 || p["expected"] != server ||
      !same(grant["secret"].toString().toUtf8(),
            p["secret"].toString().toUtf8())) {
    *e = QStringLiteral("服务器配对无效、已撤销或身份已变化。");
    return {};
  }
  const auto session = grant["session"].toString();
  if (action == "revoke") {
    grant["state"] = 0;
    grants[index] = grant;
    auto next = m_data;
    next["grants"] = grants;
    return save(next, e) ? QJsonObject{{"state", 0}} : QJsonObject{};
  }
  // 已配对的对端也必须复核原会话；撤销配对本身不需要正文权限。
  if (!m_host.chat.transfer()->canRead(session)) {
    *e = QStringLiteral("服务器配对无效、已撤销或身份已变化。");
    return {};
  }
  if (action == "snapshot") {
    auto out =
        m_host.chat.conversationSnapshot(session, p["before"].toString(), e);
    out["agent"] = m_host.chat.agent()->remoteAgentAccess(session, 0, {}, e);
    return out;
  }
  if (action == "text")
    return sharing::SharedContent(m_host.chat)
        .text(session,
              {{"message", p["message"]},
               {"revision", p["revision"]},
               {"offset", p["offset"]}},
              e);
  if (action == "stop" || action == "approve")
    return m_host.chat.agent()->remoteAgentAccess(
        session, action == "stop" ? 1 : 2, p, e);
  if (action == "send") {
    const auto key = p["request"].toString(), prompt = p["prompt"].toString();
    if (QUuid(key).isNull() || !p["prompt"].isString() ||
        prompt.trimmed().isEmpty() || prompt.size() > 32768 ||
        prompt.contains(QChar::Null)) {
      *e = QStringLiteral("远程消息或幂等标识无效。");
      return {};
    }
    const auto digest = hash((grant["id"].toString() + '\n' + prompt).toUtf8());
    auto requests = m_data["requests"].toObject();
    if (requests.contains(key)) {
      auto old = requests[key].toObject();
      if (old["digest"] != digest) {
        *e = QStringLiteral("相同请求ID的消息内容不一致。");
        return {};
      }
      old.remove("digest");
      return old;
    }
    if (requests.size() >= 4096) {
      *e = QStringLiteral("远程消息收据已满，未执行新任务。");
      return {};
    }
    // 先持久化发送意图；中断只能查询同一ID，禁止自动重放有副作用的任务。
    QJsonObject record{{"digest", digest}, {"state", 0}, {"session", session}};
    requests[key] = record;
    auto next = m_data;
    next["requests"] = requests;
    if (!save(next, e))
      return {};
    QString reason;
    auto run = m_host.invoke(
        "sessions.send", {{"session", session}, {"prompt", prompt}}, &reason);
    record["state"] = reason.isEmpty() ? 1 : 2;
    record["run"] = run["run"];
    record["detail"] = reason;
    requests[key] = record;
    next = m_data;
    next["requests"] = requests;
    if (!save(next, e))
      return {};
    record.remove("digest");
    return record;
  }
  *e = QStringLiteral("服务器配对接口不支持此操作。");
  return {};
}
} // namespace exagent::ssh
