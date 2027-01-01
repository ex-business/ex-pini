#pragma once
#include <QElapsedTimer>
#include <QJsonObject>
#include <QMainWindow>
#include <QPointer>
#include <QSet>
#include <QTimer>

class QBoxLayout;
class Channel;
class PrivatePage;
class QWebEngineProfile;
class QWebEngineView;
class QLineEdit;
class QPushButton;
class QListWidget;
class QLabel;
class QDialog;
class QStackedWidget;

class BrowserWindow final : public QMainWindow {
public:
  BrowserWindow(QWebEngineProfile *profile, Channel *channel);
  ~BrowserWindow() override;

private:
  // 每份快照最多授权一步，接管和过期可从任意未执行状态返回空闲。
  enum Phase {
    Idle = 0,
    Reading = 1,
    Selecting = 2,
    Sharing = 3,
    Shared = 4,
    Requesting = 5,
    Reviewing = 6,
    Checking = 7,
    Executing = 8
  };
  void buildUi();
  void navigate();
  void setupReadingTools(QBoxLayout *tools);
  void search(bool backward);
  void toggleSearch();
  void adjustZoom(int change);
  void capture(bool excerpt);
  void preview();
  void showDraft(const QString &draft, const QJsonArray &refs);
  void receive(const QJsonObject &event);
  void request(int kind);
  void execute();
  bool eventFilter(QObject *object, QEvent *event) override;
  void reset(const QString &notice);
  void setPhase(Phase value, const QString &notice);
  void render();
  void discardOnInput();
  bool live(const QString &id) const;
  QString program(int action, int ref) const;
  Channel *pipe;
  PrivatePage *page;
  QWebEngineView *view = nullptr;
  QStackedWidget *pages = nullptr;
  QListWidget *items = nullptr;
  QLabel *status = nullptr, *linkState = nullptr, *headline = nullptr,
         *summary = nullptr;
  QWidget *findBar = nullptr;
  QLineEdit *findInput = nullptr;
  QLabel *findResult = nullptr;
  QPushButton *showChat = nullptr, *zoom = nullptr, *findButton = nullptr;
  int mode = 0, access = 0, zoomLevel = 100;
  bool supportsSync = false;
  QLineEdit *address = nullptr, *goal = nullptr;
  QPushButton *quote = nullptr, *scan = nullptr, *next = nullptr,
              *confirm = nullptr, *takeover = nullptr, *back = nullptr,
              *forward = nullptr, *reload = nullptr;
  QPointer<QDialog> previewDialog;
  QTimer timeout, expiry;
  QElapsedTimer age;
  bool excerptOnly = false, linked = false, loaded = false;
  Phase phase = Idle;
  QString snapshot, script;
  QUrl source;
  QJsonObject proposed;
  QSet<int> selection;
};
