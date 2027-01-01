#include "private_page.h"
#include <QWebEngineCertificateError>
#include <QWebEngineDownloadRequest>
#include <QWebEngineFileSystemAccessRequest>
#include <QWebEngineHistory>
#include <QWebEnginePermission>
#include <QWebEngineSettings>
#include <QWebEngineUrlRequestInterceptor>

namespace {
// 仅允许普通网页资源。页面不能利用自定义协议打开其他应用或读取本地文件。
class NetworkBoundary final : public QWebEngineUrlRequestInterceptor {
public:
  using QWebEngineUrlRequestInterceptor::QWebEngineUrlRequestInterceptor;
  void interceptRequest(QWebEngineUrlRequestInfo &info) override {
    const QUrl url = info.requestUrl();
    if (PrivatePage::allowed(url))
      return;
    if (info.resourceType() !=
            QWebEngineUrlRequestInfo::ResourceTypeMainFrame &&
        (url.scheme() == "data" || url.scheme() == "blob" ||
         url == QUrl("about:blank")))
      return;
    info.block(true);
  }
};
} // namespace
bool PrivatePage::allowed(const QUrl &url) {
  return url.isValid() && !url.host().isEmpty() && url.userInfo().isEmpty() &&
         (url.scheme() == "https" || url.scheme() == "http");
}
QUrl PrivatePage::origin(const QUrl &url) {
  if (!allowed(url))
    return {};
  QUrl result;
  result.setScheme(url.scheme());
  result.setHost(url.host());
  if (url.port() != (url.scheme() == "https" ? 443 : 80))
    result.setPort(url.port());
  return result;
}
PrivatePage::PrivatePage(QWebEngineProfile *profile, QObject *parent)
    : QWebEnginePage(profile, parent) {
  // 每次启动单独创建无磁盘存储名的配置，不借用默认浏览器、Pini 工作区或其会话
  // Cookie。
  profile->setUrlRequestInterceptor(new NetworkBoundary(profile));
  profile->setPersistentPermissionsPolicy(
      QWebEngineProfile::PersistentPermissionsPolicy::AskEveryTime);
  for (auto attr : {QWebEngineSettings::JavascriptCanOpenWindows,
                    QWebEngineSettings::JavascriptCanAccessClipboard,
                    QWebEngineSettings::JavascriptCanPaste,
                    QWebEngineSettings::LocalContentCanAccessFileUrls,
                    QWebEngineSettings::LocalContentCanAccessRemoteUrls,
                    QWebEngineSettings::ScreenCaptureEnabled,
                    QWebEngineSettings::NavigateOnDropEnabled,
                    QWebEngineSettings::PluginsEnabled,
                    QWebEngineSettings::PdfViewerEnabled,
                    QWebEngineSettings::FullScreenSupportEnabled,
                    QWebEngineSettings::DnsPrefetchEnabled})
    settings()->setAttribute(attr, false);
  settings()->setAttribute(QWebEngineSettings::WebRTCPublicInterfacesOnly,
                           true);
  settings()->setUnknownUrlSchemePolicy(
      QWebEngineSettings::DisallowUnknownUrlSchemes);
  connect(profile, &QWebEngineProfile::downloadRequested, this,
          [this](QWebEngineDownloadRequest *r) {
            r->cancel();
            emit blocked();
          });
  connect(this, &QWebEnginePage::permissionRequested, this,
          [](QWebEnginePermission p) { p.deny(); });
  connect(this, &QWebEnginePage::fileSystemAccessRequested, this,
          [](QWebEngineFileSystemAccessRequest r) { r.reject(); });
  connect(this, &QWebEnginePage::certificateError, this,
          [](auto e) { e.rejectCertificate(); });
}
void PrivatePage::openAddress(const QUrl &url) {
  if (!allowed(url))
    return;
  requestedOrigin = origin(url);
  setUrl(url);
}
void PrivatePage::navigateHistory(bool forward) {
  // 只信任用户明确选中的历史项，脚本不能借用此入口跳到其他站点。
  const auto item = forward ? history()->forwardItem() : history()->backItem();
  if (!item.isValid() || !allowed(item.url()))
    return;
  requestedOrigin = origin(item.url());
  history()->goToItem(item);
}
bool PrivatePage::acceptNavigationRequest(const QUrl &target, NavigationType,
                                          bool mainFrame) {
  if (!mainFrame)
    return allowed(target) || target == QUrl("about:blank");
  // 跨站仅接受用户输入的网址和选中的历史项，网页重定向和 Agent
  // 动作没有这个入口。
  const auto destination = origin(target);
  if (!destination.isEmpty() && destination == requestedOrigin) {
    return true;
  }
  emit blocked();
  return false;
}
