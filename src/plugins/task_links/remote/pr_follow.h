#pragma once
#include "application/chat/chat_controller.h"
#include "task_remote.h"
#include <QTimer>
namespace exagent {
class PrFollow : public QObject {
  Q_OBJECT
  QML_NAMED_ELEMENT(PrFollow)
  Q_PROPERTY(QString notice READ notice NOTIFY changed)
  Q_PROPERTY(QString session READ session NOTIFY changed)
  Q_PROPERTY(bool following READ following NOTIFY changed)
  Q_PROPERTY(bool decision READ decision NOTIFY changed)
  Q_PROPERTY(bool loading READ loading NOTIFY changed)
public:
  explicit PrFollow(QObject *parent = nullptr);
  QString notice() const { return message; }
  QString session() const { return binding.value("session").toString(); }
  bool following() const { return !binding.isEmpty(); }
  bool loading() const { return phase != Idle; }
  bool decision() const { return !pendingHead.isEmpty(); }
  // 跟进任务只使用当前实例的控制器，桌面不得传递进程内指针。
  void bindRuntime(ChatController *owner) { runtime = owner; }
  Q_INVOKABLE bool isEmployee(const QString &session) const { return isEmployee(runtime, session); }
  Q_INVOKABLE void start(const QString &address) { start(runtime, address); }
  bool isEmployee(ChatController *host, const QString &session) const;
  void start(ChatController *host, const QString &address);
  Q_INVOKABLE void stop();
  Q_INVOKABLE void check(bool extra);
signals:
  void changed();

private:
  enum Phase { Idle = 0, Detail = 1, Checks = 2, Reviews = 3 };
  void advance();
  void finish(QString text);
  void dispatch();
  bool valid() const;
  TaskRemote remote;
  QTimer timer;
  QPointer<ChatController> chat, runtime;
  QVariantMap binding;
  QString url, profile, model, message, head, pendingHead, approvedHead;
  QVariantList events;
  Phase phase = Idle;
};
} // namespace exagent
