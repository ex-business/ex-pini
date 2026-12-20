#include "worker_session.h"
#include "package.h"
#include "runtime/peer.h"
#include <QCoreApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QUuid>
#include <memory>
namespace exagent::plugins {
WorkerSession::WorkerSession(QJsonObject m, HostCall host, QObject *parent)
    : QObject(parent), m_manifest(std::move(m)), m_hostCall(std::move(host)) {
  m_deadline.setSingleShot(true);
  m_idle.setSingleShot(true);
  m_budget.setInterval(100);
  connect(&m_deadline, &QTimer::timeout, this, [this] {
    fail(QStringLiteral("插件启动或命令超过5秒预算，worker已停止。"));
  });
  connect(&m_idle, &QTimer::timeout, this,
          [this] { fail(QStringLiteral("插件worker空闲60秒已回收。")); });
  connect(&m_budget, &QTimer::timeout, this, &WorkerSession::monitor);
  connect(&m_process, &QProcess::finished, this,
          [this](int, QProcess::ExitStatus) {
            if (!m_stopped)
              fail(QStringLiteral("插件worker已退出，未自动重放命令。"));
          });
  connect(&m_process, &QProcess::errorOccurred, this,
          [this](QProcess::ProcessError error) {
            if (error == QProcess::FailedToStart)
              fail(QStringLiteral("插件worker无法启动。"));
          });
  connect(&m_process, &QProcess::readyReadStandardOutput, this,
          [this] { m_process.readAllStandardOutput(); });
  connect(&m_process, &QProcess::readyReadStandardError, this,
          [this] { m_process.readAllStandardError(); });
  connect(&m_server, &QLocalServer::newConnection, this,
          &WorkerSession::connected);
  QTimer::singleShot(0, this, &WorkerSession::start);
}
WorkerSession::~WorkerSession() { stop(); }
void WorkerSession::stop() {
  if (m_stopped)
    return;
  m_stopped = true;
  m_deadline.stop();
  m_budget.stop();
  m_idle.stop();
  m_server.close();
  if (m_channel) {
    disconnect(m_channel, nullptr, this, nullptr);
    m_channel->abort(QStringLiteral("插件worker已撤销。"));
  }
  disconnect(&m_process, nullptr, this, nullptr);
  m_process.kill();
  m_process.waitForFinished(300);
}
void WorkerSession::fail(QString error) {
  if (m_stopped)
    return;
  auto job = m_job;
  auto effect = m_effect;
  m_job.clear();
  stop();
  if (!job.isEmpty())
    emit completed(job, {}, error, effect);
  emit failed(error);
}
void WorkerSession::monitor() {
  if (m_process.state() != QProcess::Running)
    return;
  const auto used = workerMemory(m_process.processId());
  if (used == 0) {
    if (++m_unknownBudget >= 5)
      fail(QStringLiteral("无法核对worker内存预算，已停止执行。"));
    return;
  }
  m_unknownBudget = 0;
  if (used > 512ULL * 1024 * 1024)
    fail(QStringLiteral("插件worker超过512MiB内存预算，已停止。"));
}
void WorkerSession::start() {
  if (m_stopped)
    return;
  auto name = "ex-plugin-" + QUuid::createUuid().toString(QUuid::WithoutBraces);
  m_secret = QUuid::createUuid().toString(QUuid::Id128) +
             QUuid::createUuid().toString(QUuid::Id128);
  m_server.setSocketOptions(QLocalServer::UserAccessOption);
  if (!m_server.listen(name)) {
    fail(QStringLiteral("无法建立插件私有通信通道。"));
    return;
  }
  m_deadline.start(5000);
  m_budget.start();
  m_process.start(runtime::peer("pini-plugin-host"), {"--plugin-worker"});
  m_process.write(
      QJsonDocument(QJsonObject{{"socket", name}, {"token", m_secret}})
          .toJson(QJsonDocument::Compact) +
      '\n');
  m_process.closeWriteChannel();
}
void WorkerSession::connected() {
  while (auto socket = m_server.nextPendingConnection()) {
    if (m_channel || ++m_connections > 4) {
      socket->abort();
      socket->deleteLater();
      continue;
    }
    auto channel = new ipc::RpcChannel(socket, this);
    auto authenticated = std::make_shared<bool>(false);
    QTimer::singleShot(1000, channel, [channel, authenticated] {
      if (!*authenticated)
        channel->abort(QStringLiteral("插件握手超时。"));
    });
    connect(
        channel, &ipc::RpcChannel::requestReceived, this,
        [this, channel, authenticated](const QString &id, const QString &method,
                                       const QJsonObject &p) {
          // 先用stdin传入的随机凭据认证本次worker，再发送冻结脚本；令牌不进入参数或日志。
          if (!*authenticated) {
            if (method != "plugin.hello" || p["token"] != m_secret) {
              channel->abort(QStringLiteral("插件握手认证失败。"));
              return;
            }
            *authenticated = true;
            m_channel = channel;
            m_server.close();
            channel->respond(id, QJsonObject{{"version", 1}});
            QString error;
            auto script = packageFile(m_manifest,
                                      m_manifest["worker"].toString(), &error);
            if (!error.isEmpty()) {
              fail(error);
              return;
            }
            QJsonArray commands;
            for (auto v : m_manifest["commands"].toArray())
              commands.append(v.toObject()["id"]);
            m_startRequest = channel->request(
                "plugin.start",
                {{"script", QString::fromUtf8(script)}, {"commands", commands}},
                5000);
            return;
          }
          if (method != "plugin.host" || m_job.isEmpty() || p["job"] != m_job ||
              !p["params"].isObject() || ++m_capCalls > 16 ||
              QJsonDocument(p).toJson(QJsonDocument::Compact).size() > 65536) {
            channel->reject(id, -32602,
                            QStringLiteral("插件能力请求不在活动命令范围内。"));
            return;
          }
          QString error;
          if (p["method"] != "settings.read") m_effect = true;
          auto result = m_hostCall(p["method"].toString(),
                                   p["params"].toObject(), &error);
          if (error.isEmpty())
            channel->respond(id, QJsonObject{{"value", result}});
          else
            channel->reject(id, -32020, error);
        });
    connect(channel, &ipc::RpcChannel::responseReceived, this,
            [this](const QString &id, QJsonValue value) {
              if (id == m_startRequest) {
                if (value.toObject()["ready"].toInt() != 1) {
                  fail(QStringLiteral("插件初始化响应无效。"));
                  return;
                }
                m_ready = true;
                m_deadline.stop();
                m_idle.start(60000);
                emit initialized();
              } else if (id == m_callRequest) {
                auto job = m_job;
                m_job.clear();
                m_deadline.stop();
                m_idle.start(60000);
                if (QJsonDocument(value.toObject())
                        .toJson(QJsonDocument::Compact)
                        .size() > 65536) {
                  emit completed(job, {}, QStringLiteral("插件结果超过64KiB。"),
                                 m_effect);
                  return;
                }
                emit completed(job, value.toObject(), {}, m_effect);
              }
            });
    connect(channel, &ipc::RpcChannel::requestFailed, this,
            [this](const QString &id, int, const QString &error) {
              if (id == m_startRequest || id == m_callRequest)
                fail(error);
            });
    connect(channel, &ipc::RpcChannel::disconnected, this,
            [this, authenticated] {
              if (*authenticated && !m_stopped)
                fail(QStringLiteral("插件通信中断，未自动重放命令。"));
            });
  }
}
bool WorkerSession::invoke(const QString &job, const QString &command,
                           const QJsonObject &params) {
  if (!m_ready || m_stopped || !m_job.isEmpty() || !m_channel)
    return false;
  m_idle.stop();
  m_job = job;
  m_effect = false;
  m_capCalls = 0;
  m_deadline.start(5000);
  m_callRequest = m_channel->request(
      "plugin.invoke", {{"job", job}, {"command", command}, {"params", params}},
      5000);
  if (m_callRequest.isEmpty()) {
    fail(QStringLiteral("插件调用通道不可写。"));
    return false;
  }
  return true;
}
} // namespace exagent::plugins
