#include "network_service.h"
#include "plugins/lan_nodes/node_service.h"
#include "plugins/lan_nodes/node_protocol.h"
#include "plugins/ssh_workspace/ssh_service.h"
#include <QDateTime>
#include <QFileInfo>
#include <QJsonDocument>
#include <QUuid>
#include <QtConcurrent>
namespace exagent::mesh {
namespace {
QString id() { return QUuid::createUuid().toString(QUuid::WithoutBraces); }
QJsonObject find(const QJsonArray &array, const QString &id) {
  for (const auto &v : array)
    if (v.toObject()["id"] == id)
      return v.toObject();
  return {};
}
bool flag(const QJsonValue &v) {
  return v.isDouble() && (v.toDouble() == 0 || v.toDouble() == 1);
}
} // namespace
Service::Service(control::Host &host)
    : QObject(&host), m_host(host),
      m_transport(std::make_unique<SshTransport>()) {
  m_config = m_journal.configuration();
  if (m_config.isEmpty())
    m_config = {
        {"version", 1}, {"hosts", QJsonArray{}}, {"workers", QJsonArray{}}};
  m_timer.setInterval(3000);
  connect(&m_timer, &QTimer::timeout, this, &Service::pump);
  connect(host.chat.agent(), &AgentController::runEnded, this,
          [this](const QString &, const QString &, int, const QString &) {
            QTimer::singleShot(0, this, &Service::pump);
          });
  const QList<QPair<QString, QSet<QString>>> commands{
      {"hosts", {}},
      {"workers", {}},
      {"jobs", {}},
      {"receipts", {}},
      {"requests", {"id"}},
      {"addHost", {"name", "sshHost", "instance", "program", "endpoint"}},
      {"addLanHost", {"connection"}},
      {"probe", {"host"}},
      {"publish", {"session", "peer", "label", "labels", "automatic"}},
      {"unpublish", {"worker"}},
      {"create", {"owner", "text", "agent", "host", "labels", "decision"}},
      {"approve", {"job", "allow"}},
      {"resolve", {"receipt", "allow"}},
      {"archive", {"kind", "id"}},
      {"capabilities", {"peer"}},
      {"receive", {"request"}},
      {"status", {"peer", "dispatch", "token"}},
      {"ack", {"peer", "dispatch", "token"}}};
  for (const auto &c : commands)
    host.add("mesh." + c.first, c.second,
             [this, a = c.first](const QJsonObject &p, QString *e) {
               return execute(a, p, e);
             });
  host.chat.setNetworkWorkers(this);
  connect(&m_loader, &QFutureWatcher<QJsonObject>::finished, this, [this] {
    const auto data = m_loader.result();
    if (data.contains("error")) {
      notify(data["error"].toString());
      return;
    }
    // 持久化损坏不能退回首次派发路径，尤其不能给已经发送的任务生成新派发标识。
    for (auto kind : {"jobs", "receipts"})
      for (auto value : data[kind].toArray()) {
        const auto row = value.toObject();
        const auto envelope = row["envelope"].toObject();
        QString error;
        const auto integer = [](QJsonValue v, int min, int max) {
          return v.isDouble() && v.toDouble() == v.toInt(-1) &&
                 v.toInt(-1) >= min && v.toInt(-1) <= max;
        };
        bool valid = row["version"].toDouble(-1) == 1 &&
                     uuid(row["id"].toString()) && integer(row["state"], 0, 5);
        if (QString(kind) == "jobs") {
          valid = valid && integer(row["phase"], 0, 3) &&
                  !row["owner"].toString().isEmpty() &&
                  !row["project"].toString().isEmpty() &&
                  agentKind(row["agent"].toString()) && row["text"].isString();
          if (envelope.isEmpty())
            valid = valid && !row.contains("envelope") &&
                    !row.contains("target") &&
                    row["phase"].toInt() == Prepared &&
                    row["state"].toInt() <= Decision;
          else
            valid =
                valid && validRequest(envelope, &error) &&
                !this->host(row["target"].toString()).isEmpty() &&
                envelope["task"] == row["id"] &&
                envelope["ownerSession"] == row["owner"] &&
                envelope["ownerHost"] == m_host.chat.agent()->workerHost() &&
                envelope["targetHost"] ==
                    this->host(row["target"].toString())["instance"];
        } else {
          valid = valid && validRequest(envelope, &error) &&
                  envelope["dispatch"] == row["id"] &&
                  envelope["worker"] == row["worker"] &&
                  envelope["targetHost"] == m_host.chat.agent()->workerHost() &&
                  !publication(row["worker"].toString()).isEmpty();
          if (row["state"] == Working)
            valid = valid && uuid(row["run"].toString());
        }
        if (row.contains("run"))
          valid = valid && uuid(row["run"].toString());
        if (!valid) {
          notify(QStringLiteral(
              "网络协作日志字段或关联损坏，已保留文件并停止自动派发。"));
          return;
        }
        if (QString(kind) == "jobs")
          m_jobs.insert(row["id"].toString(), row);
        else
          m_receipts.insert(row["id"].toString(), row);
      }
    m_ready = true;
    m_timer.start();
    emit changed();
    QTimer::singleShot(0, this, &Service::pump);
  });
  if (!m_journal.ready()) {
    notify(m_journal.error());
    return;
  }
  if (!m_config["hosts"].isArray() || !m_config["workers"].isArray() ||
      m_config["hosts"].toArray().size() > 32 ||
      m_config["workers"].toArray().size() > 128) {
    notify(QStringLiteral("网络协作注册表无效。"));
    return;
  }
  m_loader.setFuture(QtConcurrent::run(
      [root = m_journal.rootPath()] { return Journal::loadSnapshot(root); }));
}
Service::~Service() {
  m_closing = true;
  m_timer.stop();
  m_transport.reset();
}
void Service::notify(QString error) {
  if (m_error != error)
    qWarning().noquote() << QStringLiteral("网络协作状态异常：") << error;
  m_error = std::move(error);
  emit changed();
}
QVariantMap Service::operate(const QString &a, const QVariantMap &p) {
  QString error;
  auto result =
      m_host.invoke("mesh." + a, QJsonObject::fromVariantMap(p), &error);
  return error.isEmpty()
             ? QVariantMap{{"ok", true}, {"result", result.toVariantMap()}}
             : QVariantMap{{"ok", false}, {"error", error}};
}
QVariantList Service::hosts() const {
  QVariantList out;
  for (auto v : m_config["hosts"].toArray()) {
    auto row = v.toObject();
    row["online"] = m_seen.value(row["id"].toString()) >
                            QDateTime::currentMSecsSinceEpoch() - 15000
                        ? 1
                        : 0;
    row["capacity"] = m_capabilities.value(row["id"].toString())["workers"];
    out.append(row.toVariantMap());
  }
  return out;
}
QVariantList Service::workers() const {
  return m_config["workers"].toArray().toVariantList();
}
QVariantList Service::jobs() const {
  QVariantList out;
  for (auto row : m_jobs)
    out.append(publicJob(row).toVariantMap());
  return out;
}
QVariantList Service::receipts() const {
  QVariantList out;
  for (auto row : m_receipts)
    out.append(publicJob(row).toVariantMap());
  return out;
}
QJsonObject Service::host(const QString &id) const {
  return find(m_config["hosts"].toArray(), id);
}
QJsonObject Service::publication(const QString &id) const {
  return find(m_config["workers"].toArray(), id);
}
bool Service::store(const QString &kind, QJsonObject row) {
  auto &map = kind == "jobs" ? m_jobs : m_receipts;
  auto key = row["id"].toString();
  if (map.value(key) == row)
    return true;
  if (!m_journal.put(kind, row)) {
    notify(m_journal.error());
    return false;
  }
  map.insert(key, row);
  emit changed();
  return true;
}
bool Service::configure(QJsonObject data, QString *error) {
  if (!m_journal.configure(data)) {
    *error = m_journal.error();
    return false;
  }
  m_config = std::move(data);
  emit changed();
  return true;
}
void Service::requestRecord(QString id, int state, QJsonObject result,
                            QString error) {
  m_requests[id] = {
      {"id", id}, {"state", state}, {"result", result}, {"error", error}};
  while (m_requests.size() > 50) {
    auto key = m_requests.keys().first();
    if (key == id)
      break;
    m_requests.remove(key);
  }
  emit changed();
}
bool Service::call(const QJsonObject &h, const QString &method,
                   const QJsonObject &params, Transport::Callback done) {
  const auto key = h["id"].toString();
  if (m_closing || m_busy.contains(key) || m_busy.size() >= 2)
    return false;
  if (h["transport"].toInt() == 2) {
    auto *nodes=qobject_cast<lan::Service *>(m_host.chat.lanNodes());
    const auto connection=nodes?nodes->peer(h["connection"].toString()):QJsonObject{};
    if(!nodes||connection["node"]!=h["instance"]||connection["state"]!=lan::Active){done({},QStringLiteral("局域网节点连接已失效或被撤销。"));return true;}
    m_busy.insert(key);
    nodes->call(h["connection"].toString(),method,params,[this,key,expected=h["instance"].toString(),done](QJsonObject result,QString error){
      m_busy.remove(key);
      if(error.isEmpty()&&(result["version"]!=1||result["host"]!=expected)){error=QStringLiteral("局域网协作实例身份或协议不匹配。");result={};}
      if(!error.isEmpty()){m_seen.remove(key);m_retry[key]=QDateTime::currentMSecsSinceEpoch()+5000;}
      done(result,error);
    });
    return true;
  }
  auto ssh = qobject_cast<ssh::Service *>(m_host.chat.ssh());
  auto profile = ssh ? ssh->profile(h["sshHost"].toString()) : QJsonObject{};
  if (profile.isEmpty()) {
    done({}, QStringLiteral("对应SSH主机配置不可用。"));
    return true;
  }
  profile["program"] = h["program"];
  profile["endpoint"] = h["endpoint"];
  m_busy.insert(key);
  m_transport->call(
      profile, method, params,
      [this, key, expected = h["instance"].toString(), done](QJsonObject result,
                                                             QString error) {
        m_busy.remove(key);
        if (error.isEmpty() && (result["version"].toDouble() != 1 ||
                                result["host"].toString() != expected)) {
          error = QStringLiteral("远端实例身份或协议版本不匹配。");
          result = {};
        }
        if (!error.isEmpty()) {
          m_seen.remove(key);
          m_retry[key] = QDateTime::currentMSecsSinceEpoch() + 5000;
        }
        done(result, error);
      });
  return true;
}
void Service::probe(const QString &key) {
  auto h = host(key);
  if (h.isEmpty() || m_busy.contains(key))
    return;
  auto request = id();
  requestRecord(request, 0);
  if (!call(h, "mesh.capabilities",
            {{"peer", m_host.chat.agent()->workerHost()}},
            [this, key, request](QJsonObject result, QString error) {
              if (error.isEmpty()) {
                bool valid = result["workers"].isArray() &&
                             result["workers"].toArray().size() <= 128;
                for (auto value : result["workers"].toArray()) {
                  auto w = value.toObject();
                  valid = valid && uuid(w["id"].toString()) &&
                          agentKind(w["agent"].toString()) &&
                          w["label"].isString() &&
                          w["label"].toString().size() <= 80 &&
                          flag(w["ready"]) && w["labels"].isArray() &&
                          w["labels"].toArray().size() <= 16;
                  for (auto label : w["labels"].toArray())
                    valid = valid && label.isString() &&
                            label.toString().size() <= 32;
                }
                if (!valid)
                  error = QStringLiteral("远端Worker能力列表格式无效。");
              }
              if (error.isEmpty()) {
                m_capabilities[key] = result;
                m_seen[key] = QDateTime::currentMSecsSinceEpoch();
              }
              requestRecord(request, error.isEmpty() ? 2 : 3, result, error);
            }))
    requestRecord(request, 3, {}, QStringLiteral("网络通道忙，请稍后重试。"));
}
QJsonObject Service::execute(const QString &action, const QJsonObject &p,
                             QString *error) {
  if (!m_ready) {
    *error =
        m_error.isEmpty() ? QStringLiteral("网络协作日志正在载入。") : m_error;
    return {};
  }
  if (action == "hosts")
    return {{"items", QJsonArray::fromVariantList(hosts())}};
  if (action == "workers")
    return {{"items", m_config["workers"]}};
  if (action == "jobs" || action == "receipts") {
    QJsonArray rows;
    int bytes = 0;
    for (auto v : action == "jobs" ? jobs() : receipts()) {
      auto o = QJsonObject::fromVariantMap(v.toMap());
      int size = QJsonDocument(o).toJson(QJsonDocument::Compact).size();
      if (bytes + size > 200 * 1024)
        break;
      rows.append(o);
      bytes += size;
    }
    return {{"items", rows},
            {"limited", rows.size() < (action == "jobs" ? m_jobs.size()
                                                        : m_receipts.size())
                            ? 1
                            : 0}};
  }
  if (action == "requests")
    return m_requests.value(p["id"].toString());
  if (action == "capabilities")
    return capabilities(p["peer"].toString(), error);
  if (action == "receive")
    return receive(p["request"].toObject(), error);
  if (action == "status")
    return status(p, error);
  if (action == "ack")
    return acknowledge(p, error);
  if (m_host.chat.previewMode()) {
    *error = QStringLiteral("历史预览不能修改网络协作配置。");
    return {};
  }
  if (action == "addLanHost") {
    auto *nodes=qobject_cast<lan::Service *>(m_host.chat.lanNodes());
    const auto connection=nodes?nodes->peer(p["connection"].toString()):QJsonObject{};
    if(connection["direction"]!=lan::Outgoing||connection["state"]!=lan::Active||!lan::uuid(connection["node"].toString())){*error=QStringLiteral("请先加入并获准使用该局域网节点。");return {};}
    auto data=m_config;auto rows=data["hosts"].toArray();
    for(auto v:rows)if(v.toObject()["instance"]==connection["node"]){*error=QStringLiteral("此远端实例已配置。");return {};}
    if(rows.size()>=32){*error=QStringLiteral("最多配置32个协作主机。");return {};}
    QJsonObject row{{"id",id()},{"name",connection["name"]},{"instance",connection["node"]},{"transport",2},{"connection",connection["id"]}};
    rows.append(row);data["hosts"]=rows;if(!configure(data,error))return {};return row;
  }
  if (action == "addHost") {
    auto ssh = qobject_cast<ssh::Service *>(m_host.chat.ssh());
    const auto name = p["name"].toString(), instance = p["instance"].toString(),
               program = p["program"].toString(),
               endpoint = p["endpoint"].toString();
    if (!ssh || ssh->profile(p["sshHost"].toString()).isEmpty() ||
        name.trimmed().isEmpty() || name.size() > 80 || !uuid(instance) ||
        instance == m_host.chat.agent()->workerHost() ||
        !QFileInfo(program).isAbsolute() || !QFileInfo(endpoint).isAbsolute() ||
        program.size() > 4096 || endpoint.size() > 4096 ||
        program.contains(QChar::Null) || endpoint.contains(QChar::Null)) {
      *error = QStringLiteral(
          "请选择已有SSH主机并填写远端EX绝对路径、连接文件和实例ID。");
      return {};
    }
    auto data = m_config;
    auto hosts = data["hosts"].toArray();
    if (hosts.size() >= 32) {
      *error = QStringLiteral("最多配置32个协作主机。");
      return {};
    }
    for (auto v : hosts)
      if (v.toObject()["instance"] == instance) {
        *error = QStringLiteral("此远端实例已配置。");
        return {};
      }
    auto row = p;
    row["id"] = id();
    hosts.append(row);
    data["hosts"] = hosts;
    if (!configure(data, error))
      return {};
    return row;
  }
  if (action == "probe") {
    if (host(p["host"].toString()).isEmpty()) {
      *error = QStringLiteral("协作主机不存在。");
      return {};
    }
    probe(p["host"].toString());
    return {{"queued", 1}};
  }
  if (action == "publish") {
    // 在发布入口给出解决方式，避免派发后才被专属会话输入门禁拒绝。
    if (!m_host.chat.agent()->sessionExtension(p["session"].toString(), "micro-team").isEmpty()) {
      *error = QStringLiteral("团队专属会话只接收团队任务，请选择独立的本地 Agent 会话。");
      return {};
    }
    const auto descriptor =
        m_host.chat.agent()->networkWorkerDescriptor(p["session"].toString());
    if (descriptor.isEmpty() || !uuid(p["peer"].toString()) ||
        p["peer"] == m_host.chat.agent()->workerHost() ||
        !flag(p["automatic"]) || p["label"].toString().isEmpty() ||
        p["label"].toString().size() > 80 ||
        p["labels"].toArray().size() > 16) {
      *error = QStringLiteral("请配置就绪的本地Agent会话和受信任监督实例。");
      return {};
    }
    for (auto v : p["labels"].toArray())
      if (!v.isString() || v.toString().size() > 32) {
        *error = QStringLiteral("Worker标签无效。");
        return {};
      }
    auto data = m_config;
    auto workers = data["workers"].toArray();
    if (workers.size() >= 128) {
      *error = QStringLiteral("最多发布128个Worker绑定。");
      return {};
    }
    auto row = p;
    row["id"] = id();
    row["agent"] = descriptor.value("agent").toString();
    row["fingerprint"] = descriptor.value("fingerprint").toString();
    row["project"] = descriptor.value("project").toString();
    row["enabled"] = 1;
    workers.append(row);
    data["workers"] = workers;
    if (!configure(data, error))
      return {};
    return publicJob(row);
  }
  if (action == "unpublish") {
    auto data = m_config;
    auto workers = data["workers"].toArray();
    bool found = false;
    for (qsizetype i = 0; i < workers.size(); i++) {
      auto row = workers[i].toObject();
      if (row["id"] == p["worker"]) {
        row["enabled"] = 0;
        workers[i] = row;
        found = true;
      }
    }
    if (!found) {
      *error = QStringLiteral("Worker绑定不存在。");
      return {};
    }
    data["workers"] = workers;
    configure(data, error);
    return {};
  }
  if (action == "create") {
    QString lookup;
    auto owner = m_host.chat.conversationInfo(p["owner"].toString(), &lookup);
    auto text = p["text"].toString();
    if (!lookup.isEmpty() || owner.isEmpty() ||
        !agentKind(p["agent"].toString()) || text.trimmed().isEmpty() ||
        text.size() > 8192 || text.contains(QChar::Null) ||
        !flag(p["decision"]) ||
        (!p["host"].toString().isEmpty() &&
         host(p["host"].toString()).isEmpty()) ||
        p["labels"].toArray().size() > 16) {
      *error = QStringLiteral("监督会话、Agent类型或任务内容无效。");
      return {};
    }
    for (auto v : p["labels"].toArray())
      if (!v.isString() || v.toString().size() > 32) {
        *error = QStringLiteral("任务标签无效。");
        return {};
      }
    auto row = p;
    row["version"] = 1;
    row["id"] = id();
    row["state"] = p["decision"].toInt() == 1 ? Decision : Pending;
    row["phase"] = Prepared;
    row["createdAt"] =
        QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
    row["project"] = m_host.chat.agent()
                         ->networkSessionIdentity(p["owner"].toString())
                         .value("project")
                         .toString();
    if (!store("jobs", row)) {
      *error = m_error;
      return {};
    }
    QTimer::singleShot(0, this, &Service::pump);
    return publicJob(row);
  }
  if (action == "approve") {
    auto row = m_jobs.value(p["job"].toString());
    if (row.isEmpty() || row["state"].toInt() != Decision ||
        !flag(p["allow"])) {
      *error = QStringLiteral("任务不在等待决策状态。");
      return {};
    }
    if (p["allow"].toInt() == 1)
      row["state"] = Pending;
    else
      row["detail"] = QStringLiteral("监督者拒绝了派发，任务仍等待决策。");
    if (!store("jobs", row))
      *error = m_error;
    else
      QTimer::singleShot(0, this, &Service::pump);
    return publicJob(row);
  }
  if (action == "resolve") {
    auto row = m_receipts.value(p["receipt"].toString());
    if (row.isEmpty() || row["state"].toInt() != Decision ||
        !flag(p["allow"])) {
      *error = QStringLiteral("远端任务不在等待决策状态。");
      return {};
    }
    row["state"] = p["allow"].toInt() == 1 ? Pending : Failed;
    if (row["state"] == Failed)
      row["result"] = QStringLiteral("接收端拒绝了网络任务。");
    if (!store("receipts", row))
      *error = m_error;
    else
      QTimer::singleShot(0, this, &Service::pump);
    return publicJob(row);
  }
  if (action == "archive") {
    auto kind = p["kind"].toString(), key = p["id"].toString();
    auto &rows = kind == "jobs" ? m_jobs : m_receipts;
    auto row = rows.value(key);
    if ((kind != "jobs" && kind != "receipts") || row.isEmpty() ||
        (row["state"] != Completed && row["state"] != Failed) ||
        row["acked"].toInt() != 1 ||
        (kind == "jobs" && row["delivered"].toInt() != 1)) {
      *error = QStringLiteral("只有已确认回传的终态记录可以归档。");
      return {};
    }
    if (!m_journal.archive(kind, key)) {
      *error = QStringLiteral("归档失败，原记录保留。");
      return {};
    }
    rows.remove(key);
    emit changed();
    return {{"id", key}};
  }
  *error = QStringLiteral("未知网络协作操作。");
  return {};
}
void Service::pump() {
  if (!m_ready || m_closing)
    return;
  pumpReceipts();
  pumpJobs();
}
bool Service::projectBusy(const QString &project) const {
  if (!m_ready)
    return true;
  for (auto row : m_jobs)
    if (row["project"] == project &&
        (row["state"] == Pending || row["state"] == Decision ||
         row["state"] == Working || row["state"] == Uncertain ||
         row["delivered"].toInt() != 1))
      return true;
  for (auto row : m_receipts) {
    auto pub = publication(row["worker"].toString());
    if (pub["project"] == project &&
        (row["state"].toInt() < 3 || row["state"] == Uncertain))
      return true;
  }
  return false;
}
bool Service::workspaceBusy(const QString &workspace) const {
  if (!m_ready)
    return true;
  QString error;
  for (auto row : m_jobs) {
    auto info =
        m_host.chat.agent()->networkSessionIdentity(row["owner"].toString());
    if (info["workspace"] == workspace &&
        projectBusy(row["project"].toString()))
      return true;
  }
  for (auto pub : m_config["workers"].toArray()) {
    auto p = pub.toObject();
    auto info =
        m_host.chat.agent()->networkSessionIdentity(p["session"].toString());
    if (info["workspace"] == workspace && projectBusy(p["project"].toString()))
      return true;
  }
  return false;
}
} // namespace exagent::mesh
