#include "ui_session.h"
#include "package.h"
#include "plugins/plugin_lifecycle/plugin_manager.h"
#include "worker_session.h"
#include <QBuffer>
#include <QCoreApplication>
#include <QFile>
#include <QJsonDocument>
#include <QQuickWebEngineDownloadRequest>
#include <QTimer>
#include <QUuid>
#include <QWebEngineUrlRequestInfo>
#include <QWebEngineUrlRequestInterceptor>
#include <QWebEngineUrlRequestJob>
#include <QWebEngineUrlScheme>
#include <QWebEngineUrlSchemeHandler>
namespace exagent::plugins {
void registerPluginScheme() {
  QWebEngineUrlScheme scheme("ex-plugin");
  scheme.setSyntax(QWebEngineUrlScheme::Syntax::Host);
  // 允许读取同源冻结脚本；文件和其他origin仍由页面设置、CSP及拦截器共同拒绝。
  scheme.setFlags(QWebEngineUrlScheme::SecureScheme |
                  QWebEngineUrlScheme::LocalScheme |
                  QWebEngineUrlScheme::LocalAccessAllowed);
  QWebEngineUrlScheme::registerScheme(scheme);
}
namespace {
class Interceptor final : public QWebEngineUrlRequestInterceptor {
public:
  Interceptor(QString host, QObject *parent)
      : QWebEngineUrlRequestInterceptor(parent), m_host(std::move(host)) {}
  void interceptRequest(QWebEngineUrlRequestInfo &info) override {
    auto u = info.requestUrl();
    if (u == QUrl("about:blank") || u.scheme() == "data")
      return;
    if (u.scheme() != "ex-plugin" || u.host() != m_host || u.port() != -1 ||
        !u.userInfo().isEmpty())
      info.block(true);
  }

private:
  const QString m_host;
};
} // namespace
class UiSession::Handler final : public QWebEngineUrlSchemeHandler {
public:
  using QWebEngineUrlSchemeHandler::QWebEngineUrlSchemeHandler;
  QJsonObject manifest;
  QString origin;
  bool active = true;
  void requestStarted(QWebEngineUrlRequestJob *job) override {
    const auto u = job->requestUrl();
    if (!active || job->requestMethod() != "GET" || u.host() != origin ||
        u.port() != -1 || !u.userInfo().isEmpty()) {
      job->fail(QWebEngineUrlRequestJob::RequestDenied);
      return;
    }
    const auto path = u.path().mid(1);
    QString error;
    auto bytes = packageFile(manifest, path, &error);
    if (!error.isEmpty()) {
      job->fail(QWebEngineUrlRequestJob::RequestDenied);
      return;
    }
    QByteArray mime;
    if (path.endsWith(".html"))
      mime = "text/html; charset=utf-8";
    else if (path.endsWith(".js"))
      mime = "application/javascript; charset=utf-8";
    else if (path.endsWith(".css"))
      mime = "text/css; charset=utf-8";
    else if (path.endsWith(".png"))
      mime = "image/png";
    else if (path.endsWith(".jpg") || path.endsWith(".jpeg"))
      mime = "image/jpeg";
    else if (path.endsWith(".webp"))
      mime = "image/webp";
    else if (path.endsWith(".woff2"))
      mime = "font/woff2";
    else {
      job->fail(QWebEngineUrlRequestJob::RequestDenied);
      return;
    }
    // 每个页面使用独立origin/profile；仅可读取本版本列出的资源，禁止连接、框架、表单及网络。
    job->setAdditionalResponseHeaders(
        {{"Content-Security-Policy",
          "default-src 'none'; script-src ex-plugin:; style-src ex-plugin: "
          "'unsafe-inline'; img-src ex-plugin: data:; font-src ex-plugin:; "
          "connect-src 'none'; frame-src 'none'; worker-src 'none'; object-src "
          "'none'; base-uri 'none'; form-action 'none'"},
         {"X-Content-Type-Options", "nosniff"}});
    auto buffer = new QBuffer(job);
    buffer->setData(bytes);
    buffer->open(QIODevice::ReadOnly);
    job->reply(mime, buffer);
  }
};
UiBridge::UiBridge(ViewClient &manager, QString id, QString hash, QObject *parent)
    : QObject(parent), m_manager(manager), m_id(std::move(id)),
      m_hash(std::move(hash)) {
  setObjectName("exPlugin");
  m_rate.start();
  connect(&manager, &ViewClient::codeRequestChanged, this,
          [this](const QString &request) {
            if (!m_pending.contains(request))
              return;
            auto result = m_manager.operate("request", {{"id", request}});
            auto row = result.value("result").toMap();
            if (result.value("ok").toBool() && row.value("state").toInt() < 3)
              return;
            auto id = m_pending.take(request);
            QJsonObject reply{{"id", id},
                              {"ok", result.value("ok").toBool() &&
                                         row.value("state").toInt() == 3}};
            if (reply["ok"].toBool())
              reply["value"] =
                  QJsonObject::fromVariantMap(row.value("result").toMap())
                      .value("value");
            else
              reply["error"] =
                  row.value("error", result.value("error")).toString();
            emit completed(QString::fromUtf8(
                QJsonDocument(reply).toJson(QJsonDocument::Compact)));
          });
}
void UiBridge::post(const QString &message) {
  if (!m_active)
    return;
  if (m_rate.elapsed() >= 1000) {
    m_rate.restart();
    m_count = 0;
  }
  if (++m_count > 20 || message.toUtf8().size() > 32768)
    return;
  auto p = QJsonDocument::fromJson(message.toUtf8()).object();
  auto local = p["id"].toString();
  if (local.isEmpty() || local.size() > 64)
    return;
  QString error;
  auto manifest = m_manager.authorized(m_id, m_hash, &error);
  if (manifest.isEmpty() || !p["params"].isObject() || m_pending.size() >= 8) {
    emit completed(QString::fromUtf8(
        QJsonDocument(
            QJsonObject{
                {"id", local},
                {"ok", false},
                {"error", error.isEmpty()
                              ? QStringLiteral("UI调用队列繁忙或参数无效。")
                              : error}})
            .toJson(QJsonDocument::Compact)));
    return;
  }
  const auto result = m_manager.operate(
      "invoke", {{"id", m_id},
                 {"hash", m_hash},
                 {"command", p["command"].toString()},
                 {"params", p["params"].toObject().toVariantMap()}});
  if (!result.value("ok").toBool()) {
    emit completed(QString::fromUtf8(
        QJsonDocument(QJsonObject{{"id", local},
                                  {"ok", false},
                                  {"error", result.value("error").toString()}})
            .toJson(QJsonDocument::Compact)));
    return;
  }
  m_pending.insert(result.value("result").toMap().value("request").toString(),
                   local);
}
void UiBridge::close() {
  m_active = false;
  for (auto id : m_pending) {
    emit completed(QString::fromUtf8(
        QJsonDocument(
            QJsonObject{{"id", id},
                        {"ok", false},
                        {"error", QStringLiteral("插件页面已撤销。")}})
            .toJson(QJsonDocument::Compact)));
  }
  m_pending.clear();
}
UiSession::UiSession(ViewClient &manager, QString id, QString hash,
                     QJsonObject manifest, QString entry)
    : QObject(&manager), m_profile(new QQuickWebEngineProfile(this)),
      m_bridge(new UiBridge(manager, id, hash, this)) {
  m_profile->setOffTheRecord(true);
  m_profile->setHttpCacheType(QQuickWebEngineProfile::NoCache);
  m_profile->setPersistentCookiesPolicy(
      QQuickWebEngineProfile::NoPersistentCookies);
  const auto origin = QUuid::createUuid().toString(QUuid::Id128);
  m_profile->setUrlRequestInterceptor(new Interceptor(origin, m_profile));
  m_handler = new Handler(m_profile);
  m_handler->manifest = std::move(manifest);
  m_handler->origin = origin;
  m_profile->installUrlSchemeHandler("ex-plugin", m_handler);
  m_url.setScheme("ex-plugin");
  m_url.setHost(origin);
  m_url.setPath('/' + entry);
  connect(m_profile, &QQuickWebEngineProfile::downloadRequested, this,
          [](QQuickWebEngineDownloadRequest *r) { r->cancel(); });
  connect(&manager, &ViewClient::changed, this, [this, &manager, id, hash] {
    QString error;
    if (manager.authorized(id, hash, &error).isEmpty())
      close();
  });
  auto budget = new QTimer(this);
  budget->setInterval(500);
  connect(budget, &QTimer::timeout, this, [this] {
    if (m_active && m_renderer > 0 &&
        workerMemory(m_renderer) > 512ULL * 1024 * 1024)
      close();
  });
  budget->start();
}
QString UiSession::bootstrap() const {
  QFile asset(":/qtwebchannel/qwebchannel.js");
  if (!asset.open(QIODevice::ReadOnly))
    return {};
  return QString::fromUtf8(asset.readAll()) + QString::fromUtf8(R"JS(
(function(){'use strict';
// WebRTC数据通道不受普通HTTP拦截器覆盖；本插件页不提供该网络出口。
for(const name of ['RTCPeerConnection','webkitRTCPeerConnection','mozRTCPeerConnection','Worker','SharedWorker','showOpenFilePicker','showSaveFilePicker','showDirectoryPicker'])Object.defineProperty(window,name,{value:undefined,writable:false,configurable:false});
window.addEventListener('drop',e=>{e.preventDefault();e.stopImmediatePropagation()},true);
window.addEventListener('dragover',e=>{e.preventDefault();e.stopImmediatePropagation()},true);
const pending=new Map;let serial=0,bridge=null;
const ready=new Promise(resolve=>new QWebChannel(qt.webChannelTransport,ch=>{bridge=ch.objects.exPlugin;bridge.completed.connect(raw=>{const r=JSON.parse(raw),p=pending.get(r.id);if(!p)return;pending.delete(r.id);r.ok?p.resolve(r.value):p.reject(new Error(r.error))});resolve()}));
Object.defineProperty(window,'ex',{value:Object.freeze({invoke:(command,params)=>ready.then(()=>new Promise((resolve,reject)=>{const id=String(++serial);pending.set(id,{resolve,reject});bridge.post(JSON.stringify({id,command,params:params===undefined?{}:params}));setTimeout(()=>{if(pending.has(id)){pending.delete(id);reject(new Error('插件UI请求超时'))}},7000)}))}),writable:false,configurable:false});})();
)JS");
}
bool UiSession::permits(const QUrl &u) const {
  return m_active && u.scheme() == "ex-plugin" && u.host() == m_url.host() &&
         u.port() == -1 && u.userInfo().isEmpty();
}
void UiSession::renderer(qint64 pid) { m_renderer = pid; }
void UiSession::close() {
  if (!m_active)
    return;
  m_active = false;
  m_handler->active = false;
  if (m_bridge)
    m_bridge->close();
  m_url = QUrl("about:blank");
  emit revoked();
}
void UiSession::release() {
  close();
  QTimer::singleShot(0, this, &QObject::deleteLater);
}
ViewClient::ViewClient(QObject *source,std::function<QVariantMap(QString,QString)> verify)
    :service(source),check(std::move(verify)) {
  connect(source,SIGNAL(changed()),this,SIGNAL(changed()));
  connect(source,SIGNAL(codeRequestChanged(QString)),this,SIGNAL(codeRequestChanged(QString)));
}
QJsonObject ViewClient::authorized(const QString &id,const QString &hash,QString *error) const {
  auto r=check(id,hash);
  *error=r.value("error").toString();
  if(r.isEmpty()) *error=QStringLiteral("无法核对插件授权。");
  return QJsonObject::fromVariantMap(r.value("manifest").toMap());
}
QVariantMap ViewClient::operate(const QString &action,const QVariantMap &params) {
  QVariantMap result;
  if(service)QMetaObject::invokeMethod(service,"operate",Qt::DirectConnection,
    Q_RETURN_ARG(QVariantMap,result),Q_ARG(QString,action),Q_ARG(QVariantMap,params));
  return result;
}
QObject *ViewClient::createView(const QString &id, const QString &hash,
                             const QString &panel) {
  QString error;
  auto manifest = authorized(id, hash, &error);
  if (!qEnvironmentVariable("QTWEBENGINE_DISABLE_SANDBOX").isEmpty() ||
      qEnvironmentVariable("QTWEBENGINE_CHROMIUM_FLAGS")
          .contains("--no-sandbox") ||
      QCoreApplication::arguments().contains("--no-sandbox")) {
    error = QStringLiteral("当前环境关闭了WebEngine沙箱，不能打开代码插件UI。");
  }
  QString entry;
  for (auto p : manifest["panels"].toArray())
    if (p.toObject()["id"] == panel)
      entry = p.toObject()["entry"].toString();
  int active = 0;
  for (auto v :
       findChildren<UiSession *>(QString{}, Qt::FindDirectChildrenOnly))
    if (v->active())
      active++;
  if (!error.isEmpty() || manifest["execution"].toInt() != 3 ||
      entry.isEmpty() || active >= 4 || !packageAvailable(manifest, &error)) {
    m_viewError = error.isEmpty()
                      ? QStringLiteral("面板未声明或已达到4个隔离UI限制。")
                      : error;
    emit changed();
    return nullptr;
  }
  m_viewError.clear();
  return new UiSession(*this, id, hash, manifest, entry);
}
} // namespace exagent::plugins

// 面板元对象随桌面实现单独链接，避免聚合 MOC 将浏览器带入后台宿主。
#include "moc_ui_session.cpp"
