#pragma once
#include <QObject>
#include <QPointF>
#include <QProcess>
#include <QRect>
#include <QTimer>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

// 仅在桌面装配，不向 Runtime 暴露进程启动命令。
class AvatarPlugin : public QObject {
  Q_OBJECT
  QML_ELEMENT
  QML_SINGLETON
  Q_PROPERTY(int state READ state NOTIFY changed)
  Q_PROPERTY(int mode READ mode NOTIFY changed)
public:
  enum State { Missing, Available, Running, Disabled, Failed, Changing };
  Q_ENUM(State)
  enum Mode { Hidden, Preview, Pinned, Team, Dragging };
  Q_ENUM(Mode)
  explicit AvatarPlugin(QObject *parent = nullptr);
  ~AvatarPlugin() override;
  int state() const { return status; }
  int mode() const { return display; }
  Q_INVOKABLE void refresh();
  Q_INVOKABLE void start();
  Q_INVOKABLE void stop();
  Q_INVOKABLE void present(int mode, QPointF point = {});
  Q_INVOKABLE void update(int pose, const QVariantList &members, bool motion,
                          const QString &batch, const QRect &bounds);
signals:
  void changed();
  void projectionRequested();
  void locate(QString batch, QString member, QString scope);

private:
  void send();
  void flush();
  void receive();
  void change(State next);
  QProcess child;
  QTimer startup, drain, shutdown;
  QByteArray snapshot, input;
  int selected = 0, total = 0;
  QString currentBatch, currentMember;
  QString scope;
  int projection = 0, ticket = 0;
  State status = Missing;
  Mode display = Hidden;
  QPointF location;
  bool stopping = false;
  bool fault = false;
};
