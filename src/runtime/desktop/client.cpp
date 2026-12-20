#include "client.h"
#include "commands.h"
#include "plugins/code_plugins/ui_session.h"
#include "replica.h"
#include "runtime/peer.h"
#include <QDir>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLockFile>
#include <QProcess>
#include <QQmlEngine>
#include <QThread>
#include <QTimer>
#ifdef Q_OS_UNIX
#include <unistd.h>
#endif

namespace exagent::runtime::desktop {
struct Client::State final : Link {
  QLocalSocket socket;
  QString session;
  WindowCommands window;
  QHash<int, Replica *> views;
  std::unique_ptr<plugins::ViewClient> panels;
  QList<List> pending;
  bool waiting = false, dispatching = false;
  ~State() {
    QObject::disconnect(&socket, nullptr, nullptr, nullptr);
    socket.abort();
    panels.reset();
    qDeleteAll(views);
  }
  void pump() {
    if (waiting || dispatching)
      return;
    QScopedValueRollback active(dispatching, true);
    for (;;) {
      auto r = pending.isEmpty() ? take(socket) : pending.takeFirst();
      if (r.isEmpty())
        return;
      if (r.first() == DesktopCall) {
        auto reply = window.invoke(r.value(1).toString(), r.value(2).toMap());
        send(socket, {DesktopReply, reply});
        continue;
      }
      auto *view = views.value(r.value(1).toInt());
      if (!view)
        continue;
      if (r.first() == Notify && r.size() == 5)
        session = r[4].toString();
      if (r.first() == Notify)
        view->notify(r.value(2).toInt(), r.value(3).toList());
      else if (r.first() == ModelChange)
        view->modelChange(r);
    }
  }
  QVariant reply() {
    QDeadlineTimer deadline(15000);
    QScopedValueRollback busy(waiting, true);
    while (!deadline.hasExpired()) {
      auto r = take(socket);
      if (r.isEmpty()) {
        if (!socket.waitForReadyRead(deadline.remainingTime()))
          break;
        continue;
      }
      if (r[0].toInt() == 0) {
        if (!pending.isEmpty() && !dispatching)
          QTimer::singleShot(0, &socket, [this] { pump(); });
        if (r.size() == 3)
          session = r[2].toString();
        return r.value(1);
      }
      pending.append(r);
    }
    // 断开后不能判断写入是否成功，绝不重发。
    socket.abort();
    return {};
  }
  QVariant request(const List &message) override {
    auto packet = message;
    if (packet[0] == Write || packet[0] == Invoke)
      packet.append(session);
    if (waiting || !send(socket, packet))
      return {};
    return reply();
  }
  QObject *resolve(int key) override {
    if (key <= 0)
      return nullptr;
    if (panels && panels->property("sourceKey").toInt() == key)
      return panels.get();
    if (auto *view = views.value(key))
      return view->object();
    auto spec = request({Describe, key}).toMap();
    if (spec.value("key").toInt() != key)
      return nullptr;
    if (key == 1)
      session = spec["session"].toString();
    Replica *view;
    if (spec.contains("roles"))
      view = new RowsView(*this, spec);
    else
      view = new Mirror<QObject>(*this, spec);
    views[key] = view;
    QQmlEngine::setObjectOwnership(view->object(), QQmlEngine::CppOwnership);
    if (spec["panels"].toBool()) {
      panels = std::make_unique<plugins::ViewClient>(
          view->object(), [this, key](QString id, QString hash) {
            return request({Panel, key, id, hash}).toMap();
          });
      panels->setProperty("sourceKey", key);
      QQmlEngine::setObjectOwnership(panels.get(), QQmlEngine::CppOwnership);
      return panels.get();
    }
    return view->object();
  }
  bool refused = false;
  bool connectHost() {
    QFile f(descriptor());
    QFileInfo info(f);
#ifdef Q_OS_UNIX
    if (info.ownerId() != uint(getuid()))
      return false;
#endif
    if (!info.isFile() || info.isSymLink() || info.size() > 4096 ||
        info.permissions() &
            (QFileDevice::ReadGroup | QFileDevice::ReadOther |
             QFileDevice::WriteGroup | QFileDevice::WriteOther) ||
        !f.open(QIODevice::ReadOnly))
      return false;
    const auto data = QJsonDocument::fromJson(f.readAll()).object();
    const auto name = data["socket"].toString();
    const auto secret = data["secret"].toString().toLatin1();
    if (!name.startsWith("pini-display-") || secret.size() != 64 ||
        data["protocol"] != 1)
      return false;
    socket.abort();
    socket.setReadBufferSize(limit + 4);
    socket.connectToServer(name);
    if (!socket.waitForConnected(500))
      return false;
    socket.write(secret);
    const bool accepted = reply().toBool();
    refused = !accepted;
    return accepted;
  }
};
Client::Client(QObject *parent) : QObject(parent), d(new State) {}
Client::~Client() = default;
QVariant Client::call(QVariantList request) { return d->request(request); }
QObject *Client::attach(const QString &profile) {
  // 串行化首次启动。现有宿主保持唯一写入者，窗口不得回退到本地控制器。
  QDir().mkpath(QFileInfo(descriptor()).absolutePath());
  QLockFile launch(descriptor() + ".launch");
  launch.setStaleLockTime(0);
  if (!launch.tryLock(20000))
    return nullptr;
  if (!d->connectHost()) {
    if (d->refused)
      return nullptr;
    QLockFile writer(QFileInfo(descriptor()).absolutePath() +
                     "/project-index.lock");
    writer.setStaleLockTime(0);
    if (writer.tryLock(0)) {
      writer.unlock();
      QProcess p;
      p.setProgram(peer("pini-runtime"));
      if (!profile.isEmpty())
        p.setArguments({"--instance-profile", profile});
      p.setStandardInputFile(QProcess::nullDevice());
      p.setStandardOutputFile(QProcess::nullDevice());
      p.setStandardErrorFile(QProcess::nullDevice());
      if (!p.startDetached())
        return nullptr;
    }
    QDeadlineTimer deadline(20000);
    while (!d->connectHost()) {
      if (d->refused || deadline.hasExpired())
        return nullptr;
      QThread::msleep(80);
    }
  }
  connect(
      &d->socket, &QLocalSocket::readyRead, this, [this] { d->pump(); },
      Qt::QueuedConnection);
  connect(&d->socket, &QLocalSocket::disconnected, this,
          [] { qCritical() << "运行时连接中断，未重发任何操作。"; });
  return d->resolve(1);
}
void Client::bind(QObject *root) {
  d->window.chat = d->resolve(1);
  control::registerDesktop(d->window, root);
  if (!d->request({Register, d->window.catalog}).toBool())
    qWarning() << "桌面命令目录注册失败。";
}
} // namespace exagent::runtime::desktop
