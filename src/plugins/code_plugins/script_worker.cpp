#include "script_worker.h"
#include <QCoreApplication>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QLocalSocket>
#include <QTimer>
namespace exagent::plugins {
ScriptBridge::ScriptBridge(QJSEngine &engine, ipc::RpcChannel &channel,
                           QObject *parent)
    : QObject(parent), m_engine(engine), m_channel(channel) {
  connect(&channel, &ipc::RpcChannel::responseReceived, this,
          [this](const QString &id, QJsonValue value) {
            if (m_calls.contains(id))
              reply(id, true, value.toObject());
          });
  connect(&channel, &ipc::RpcChannel::requestFailed, this,
          [this](const QString &id, int, const QString &error) {
            if (m_calls.contains(id))
              reply(id, false, {{"error", error}});
          });
}
void ScriptBridge::add(const QString &id, const QJSValue &handler) {
  if (m_initialized || !m_commands.contains(id) || !handler.isCallable() ||
      m_handlers.contains(id)) {
    m_engine.throwError(QStringLiteral("命令未声明、重复或初始化已结束。"));
    return;
  }
  m_handlers.insert(id, handler);
}
void ScriptBridge::call(const QString &local, const QString &method,
                        const QString &json) {
  auto document = QJsonDocument::fromJson(json.toUtf8());
  if (m_job.isEmpty() || local.size() > 32 || method.size() > 100 ||
      !document.isObject() || json.toUtf8().size() > 32768 || ++m_budget > 16) {
    m_engine.throwError(QStringLiteral("宿主请求超出当前命令范围或预算。"));
    return;
  }
  auto id = m_channel.request(
      "plugin.host",
      {{"job", m_job}, {"method", method}, {"params", document.object()}},
      4000);
  if (id.isEmpty()) {
    m_engine.throwError(QStringLiteral("宿主通道繁忙。"));
    return;
  }
  m_calls.insert(id, local);
}
void ScriptBridge::reply(const QString &id, bool ok, const QJsonObject &value) {
  const auto local = m_calls.take(id);
  m_api.property("deliver").call(
      {local, ok,
       QString::fromUtf8(QJsonDocument(value).toJson(QJsonDocument::Compact))});
}
void ScriptBridge::finish(const QString &job, bool ok, const QString &json) {
  if (job != m_job || m_request.isEmpty())
    return;
  auto doc = QJsonDocument::fromJson(json.toUtf8());
  auto request = m_request;
  m_request.clear();
  m_job.clear();
  m_calls.clear();
  if (!doc.isObject() || json.toUtf8().size() > 65536) {
    m_channel.reject(request, -32030,
                     QStringLiteral("插件结果无效或超过64KiB。"));
    return;
  }
  if (ok)
    m_channel.respond(request, doc.object());
  else
    m_channel.reject(request, -32030,
                     QStringLiteral("插件执行失败：") +
                         doc.object()["value"].toString().left(2048));
}
void ScriptBridge::request(const QString &id, const QString &method,
                           const QJsonObject &p) {
  if (method == "plugin.start" && !m_initialized) {
    const auto script = p["script"].toString();
    if (script.toUtf8().size() > 256 * 1024 || !p["commands"].isArray() ||
        p["commands"].toArray().size() > 64) {
      m_channel.reject(id, -32602, QStringLiteral("插件脚本或命令清单无效。"));
      return;
    }
    for (auto value : p["commands"].toArray())
      m_commands.insert(value.toString());
    QJSEngine::setObjectOwnership(this, QJSEngine::CppOwnership);
    m_engine.globalObject().setProperty("__native", m_engine.newQObject(this));
    // SDK 取自宿主内嵌资源，不能由插件目录覆盖。
    QFile sdk(":/pini/sdk/ex-sdk.js");
    if (!sdk.open(QIODevice::ReadOnly)) {
      m_channel.reject(id, -32030, QStringLiteral("插件 SDK 不可用。"));
      return;
    }
    m_api = m_engine.evaluate(QString::fromUtf8(sdk.readAll()), "ex-sdk.js");
    m_engine.globalObject().deleteProperty("__native");
    auto result = m_engine.evaluate(script, "plugin.js");
    m_initialized = true;
    if (m_api.isError() || result.isError() ||
        m_handlers.size() != m_commands.size()) {
      m_channel.reject(
          id, -32030,
          QStringLiteral("插件初始化失败或有命令未注册：") +
              (m_api.isError() ? m_api.toString() : result.toString())
                  .left(2048));
      return;
    }
    m_channel.respond(id, QJsonObject{{"ready", 1}});
    return;
  }
  if (method != "plugin.invoke" || !m_initialized || !m_request.isEmpty() ||
      !m_handlers.contains(p["command"].toString()) ||
      !ipc::identifier(p["job"].toString()) || !p["params"].isObject()) {
    m_channel.reject(id, -32602, QStringLiteral("插件命令未就绪或请求无效。"));
    return;
  }
  m_job = p["job"].toString();
  m_request = id;
  m_budget = 0;
  auto result = m_api.property("invoke").call(
      {m_job, m_handlers.value(p["command"].toString()),
       QString::fromUtf8(QJsonDocument(p["params"].toObject())
                             .toJson(QJsonDocument::Compact))});
  if (result.isError() && !m_request.isEmpty())
    finish(m_job, false,
           QString::fromUtf8(
               QJsonDocument(QJsonObject{{"value", result.toString()}})
                   .toJson(QJsonDocument::Compact)));
}
int runPluginWorker(int argc, char **argv) {
  QCoreApplication app(argc, argv);
  QFile input;
  if (!input.open(stdin, QIODevice::ReadOnly))
    return 2;
  auto bytes = input.readLine(4097);
  if (bytes.size() > 4096)
    return 2;
  auto boot = QJsonDocument::fromJson(bytes).object();
  if (boot["token"].toString().size() != 64 ||
      boot["socket"].toString().isEmpty() ||
      boot["socket"].toString().size() > 128)
    return 2;
  // RpcChannel拥有socket，必须使用堆对象，避免退出时重复销毁栈对象。
  auto *socket = new QLocalSocket;
  socket->connectToServer(boot["socket"].toString());
  if (!socket->waitForConnected(2000)) { delete socket; return 2; }
  ipc::RpcChannel channel(socket);
  QJSEngine engine;
  ScriptBridge bridge(engine, channel);
  QObject::connect(&channel, &ipc::RpcChannel::requestReceived, &bridge,
                   &ScriptBridge::request);
  QObject::connect(&channel, &ipc::RpcChannel::disconnected, &app,
                   &QCoreApplication::quit);
  const auto hello =
      channel.request("plugin.hello", {{"token", boot["token"]}}, 2000);
  QObject::connect(&channel, &ipc::RpcChannel::requestFailed, &app,
                   [&](const QString &id, int, const QString &) {
                     if (id == hello)
                       app.exit(2);
                   });
  return app.exec();
}
} // namespace exagent::plugins
