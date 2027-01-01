#pragma once
#include <QJsonObject>
#include <QPointer>
#include <QProcess>
#include <QSet>
#include <QTimer>
#include <QtQml/qqmlregistration.h>

// 仅桌面可启动的可选插件。不会注册远程、CLI 或普通代码插件可调用的执行入口。
class AgentBrowserPlugin : public QObject {
  Q_OBJECT
  QML_ELEMENT
  QML_SINGLETON
  Q_PROPERTY(QString installPath READ installPath CONSTANT)
  Q_PROPERTY(int state READ state NOTIFY changed)
  Q_PROPERTY(QString reason READ reason NOTIFY changed)
public:
  enum State {
    Missing = 0,
    Available = 1,
    Running = 2,
    Disabled = 3,
    Failed = 4,
    Changing = 5
  };
  Q_ENUM(State)
  explicit AgentBrowserPlugin(QObject *parent = nullptr);
  ~AgentBrowserPlugin() override;
  QString installPath() const;
  int state() const { return status; }
  QString reason() const { return problem; }
  Q_INVOKABLE void refresh();
  Q_INVOKABLE void start(QObject *controller);
  Q_INVOKABLE void stop();
signals:
  void changed();
  void draftPrepared();
private slots:
  void recheck();
  void scheduleSync();

private:
  void change(State next, const QString &reason = {});
  void receive();
  void handle(const QJsonObject &message);
  void send(const QJsonObject &message);
  bool bound() const;
  void detach();
  void forget();
  void fail(const QString &reason);
  QJsonObject proposal(QString *message, int *phase) const;
  void synchronize(bool manual);
  void present(bool raise);
  bool supportsSync = false;
  int lastPhase = 0;
  QPointer<QObject> chat, agent;
  QProcess child;
  QTimer startup, shutdown, syncTimer, snapshotExpiry;
  QString problem, snapshot, request, currentMessage;
  QVariantMap context;
  QSet<int> approved;
  QJsonObject reviewed;
  QByteArray input;
  int itemCount = 0;
  bool stopping = false;
  State status = Missing;
};
