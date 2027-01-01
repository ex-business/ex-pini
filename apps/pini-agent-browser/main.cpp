#include "browser_window.h"
#include "channel.h"
#include <QApplication>
#include <QFile>
#include <QWebEngineProfile>

int main(int argc, char **argv) {
  // 不将宿主或环境变量中的 Chromium 自定义参数及远程调试配置带入插件。
  const bool ipc = argc == 2 && QByteArray(argv[1]) == "--pini-ipc";
  if (argc != 1 && !ipc)
    return 2;
  qunsetenv("QTWEBENGINE_REMOTE_DEBUGGING");
  qunsetenv("QTWEBENGINE_CHROMIUM_FLAGS");
  qunsetenv("QTWEBENGINE_DISABLE_SANDBOX");
  QApplication app(argc, argv);
  app.setApplicationName("Pini Agent Browser");
  app.setStyle("Fusion");
  QFile style(":/browser/browser.qss");
  if (!style.open(QIODevice::ReadOnly))
    return 3;
  app.setStyleSheet(QString::fromUtf8(style.readAll()));
  QWebEngineProfile profile;
  if (!profile.isOffTheRecord())
    return 4;
  Channel channel;
  BrowserWindow window(&profile, ipc ? &channel : nullptr);
  window.show();
  if (ipc)
    channel.start();
  return app.exec();
}
