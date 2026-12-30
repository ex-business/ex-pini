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
  // 一个通知会同步唤醒多组 QML 绑定。仅在本次分发内复用导航标量及团队只读投影，正文、授权与方法结果始终实时获取。
  using ReadKey = QPair<int, int>;
  QSet<ReadKey> navigationProperties;
  QHash<int, List> layoutGroups;
  QHash<ReadKey, QVariant> navigationReads;
  int followKey = -1;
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
      // 分发结束即释放团队快照，即使没有下一条通知也不跨事件保留。
      navigationReads.clear();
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
  // 同步跳转时，宿主有时已在首屏重置后补齐目标所在的上一页。此时旧行号已失效，
  // 只合并仍未送达界面的消息快照，保留通知顺序及普通滚动时的增量插入。
  bool foldIntoReset(const List &event) {
    if (event.size() < 6 || event[0] != ModelChange)
      return false;
    const int change = event[2].toInt();
    if (change != 0 && change != 1)
      return false;
    for (auto it = pending.rbegin(); it != pending.rend(); ++it) {
      auto &reset = *it;
      if (reset.first() == Notify)
        continue;
      if (reset.size() != 5 || reset[0] != ModelChange || reset[1] != event[1] ||
          reset[2].toInt() != 3)
        break;
      auto ids = reset[4].toStringList();
      if (ids.isEmpty() || ids.size() != reset[3].toInt())
        break;
      // 还没创建委托，纯角色刷新会由首次读取覆盖。身份变化必须按原协议处理。
      if (change == 0)
        return event.size() == 7 && event[6].toStringList().isEmpty();
      const auto earlier = event[5].toStringList();
      if (event[3].toInt() != 0 || earlier.isEmpty() ||
          earlier.size() - 1 != event[4].toInt())
        break;
      reset[3] = int(earlier.size() + ids.size());
      reset[4] = earlier + ids;
      return true;
    }
    return false;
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
      navigationReads.clear();
      if (!foldIntoReset(r))
        pending.append(r);
    }
    // 断开后不能判断写入是否成功，绝不重发。
    socket.abort();
    return {};
  }
  QVariant request(const List &message) override {
    // 不同副本可能使用同一属性编号，必须连同对象编号区分。
    ReadKey key;
    const bool reading = dispatching && !waiting && message.size() == 3 && message[0] == Read;
    if (reading)
      key = {message[1].toInt(), message[2].toInt()};
    const bool navigation = reading && navigationProperties.contains(key);
    // 主动操作可能在回复前切换会话。不能把操作前的属性带给新会话，也不能重放写请求。
    if (message[0] != Read && message[0] != Rows && message[0] != Selection)
      navigationReads.clear();
    if (navigation && navigationReads.contains(key) &&
        socket.state() == QLocalSocket::ConnectedState && !socket.bytesAvailable())
      return navigationReads.value(key);
    // 只有支持分组的宿主才携带属性索引。分发外的主动读取仍取实时单值。
    const auto group = navigation ? layoutGroups.value(key.first) : List{};
    const bool grouped = group.contains(key.second);
    auto packet = message;
    if (grouped)
      packet.append(true);
    if (packet[0] == Write || packet[0] == Invoke)
      packet.append(session);
    if (waiting || !send(socket, packet))
      return {};
    auto result = reply();
    if (grouped) {
      const auto values = result.toList();
      if (values.size() != group.size())
        return {};
      for (qsizetype j = 0; j < group.size(); ++j)
        navigationReads.insert({key.first, group[j].toInt()}, values[j]);
      return navigationReads.value(key);
    }
    if (navigation && result.isValid())
      navigationReads.insert(key, result);
    return result;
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
    if (key == 1) {
      session = spec["session"].toString();
      followKey = spec.value("prFollow", -1).toInt();
    }
    const auto group = spec.value("layoutReads").toList();
    if (!group.isEmpty()) {
      layoutGroups.insert(key, group);
      for (const auto &index : group)
        navigationProperties.insert({key, index.toInt()});
    }
    // 只合并布局用的只读值。每个信号独立失效，写入、方法调用及新事件也会清除快照。
    for (const auto &item : spec["props"].toList()) {
      const auto property = item.toList();
      const auto name = property.value(1).toByteArray();
      if (property.value(4).toBool() || property.value(5).toBool())
        continue;
      if ((key == 1 && (name == "currentSessionId" || name == "currentProjectId" ||
                        name == "currentWorkspaceId" || name == "previewMode")) ||
          (key == followKey && name == "following") ||
          (spec.contains("identityRole") &&
           (name == "count" || name == "totalCount" || name == "hasOlder")) ||
          (spec.value("teamProjection").toBool() && name == "data") ||
          (spec.value("agentControls").toBool() && (name == "busy" || name == "terminalAgent")))
        navigationProperties.insert({key, property[0].toInt()});
    }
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
