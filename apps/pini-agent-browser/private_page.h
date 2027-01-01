#pragma once
#include <QWebEnginePage>
#include <QWebEngineProfile>

class PrivatePage final : public QWebEnginePage {
  Q_OBJECT
public:
  explicit PrivatePage(QWebEngineProfile *profile, QObject *parent);
  static bool allowed(const QUrl &url);
  static QUrl origin(const QUrl &url);
  void navigateHistory(bool forward);
  void openAddress(const QUrl &url);
signals:
  void blocked();

private:
  QUrl requestedOrigin;
  bool acceptNavigationRequest(const QUrl &url, NavigationType,
                               bool mainFrame) override;
  QWebEnginePage *createWindow(WebWindowType) override { return nullptr; }
  QStringList chooseFiles(FileSelectionMode, const QStringList &,
                          const QStringList &) override {
    return {};
  }
  void javaScriptAlert(const QUrl &, const QString &) override {}
  bool javaScriptConfirm(const QUrl &, const QString &) override {
    return false;
  }
  bool javaScriptPrompt(const QUrl &, const QString &, const QString &,
                        QString *) override {
    return false;
  }
  void javaScriptConsoleMessage(JavaScriptConsoleMessageLevel, const QString &,
                                int, const QString &) override {}
};
