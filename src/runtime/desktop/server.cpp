#include "server.h"
#include "plugins/plugin_lifecycle/plugin_manager.h"
#include "plugins/ssh_workspace/remote_workspace.h"
#include "plugins/task_links/remote/pr_follow.h"
#include "plugins/team_directory/team_directory.h"
#include "plugins/workbench_control/control_host.h"
#include "plugins/workbench_control/desktop_commands.h"
#include "wire.h"
#include <QFileInfo>
#include <QJsonDocument>
#include <QMetaMethod>
#include <QSaveFile>
#include <QScopedValueRollback>
#include <QTimer>
#include <QUuid>

namespace exagent::runtime::desktop {
namespace {
bool plain(QMetaType t) {
  switch (t.id()) {
  case QMetaType::Void:
  case QMetaType::Bool:
  case QMetaType::Int:
  case QMetaType::UInt:
  case QMetaType::LongLong:
  case QMetaType::ULongLong:
  case QMetaType::Double:
  case QMetaType::QString:
  case QMetaType::QStringList:
  case QMetaType::QVariantList:
  case QMetaType::QVariantMap:
  case QMetaType::QByteArray:
  case QMetaType::QUrl:
  case QMetaType::QImage:
    return true;
  default:
    return false;
  }
}
class Session;
QPointer<Session> current;
class Relay final : public QObject {
public:
  Relay(Session *owner, int object);
  int qt_metacall(QMetaObject::Call c, int i, void **args) override;
  Session *session;
  int key;
};
struct Export {
  QPointer<QObject> object;
  QSet<int> methods, read, write;
  Map spec;
};
class Session final : public QObject {
public:
  Session(control::Host &host, QLocalSocket *socket, QObject *directory,
          QObject *monitor);
  int expose(QObject *obj);
  QVariant execute(const List &r);
  void drain();
  List answer(const List &r) {
    auto before = host.chat.currentSessionId();
    auto value = execute(r);
    if (r.value(0) == Invoke && before != host.chat.currentSessionId())
      return {0, value, host.chat.currentSessionId()};
    return {0, value};
  }
  Map desktopCall(const QString &, const Map &);
  bool registered = false;
  bool calling = false;

  void publish(List packet) {
    if (socket->state() == QLocalSocket::ConnectedState)
      send(*socket, packet);
  }
  control::Host &host;
  QLocalSocket *socket;
  QHash<int, Export> objects;
  QHash<QObject *, int> keys;
  bool serving = false;
};
Relay::Relay(Session *owner, int object)
    : QObject(owner), session(owner), key(object) {}
int Relay::qt_metacall(QMetaObject::Call c, int i, void **args) {
  i = QObject::qt_metacall(c, i, args);
  if (i < 0 || c != QMetaObject::InvokeMetaMethod)
    return i;
  const auto source = session->objects.value(key).object;
  if (!source)
    return -1;
  const auto method = source->metaObject()->method(i);
  List values;
  for (int j = 0; j < method.parameterCount(); ++j)
    values.append(QVariant(method.parameterMetaType(j), args[j + 1]));
  if (key == 1 && method.name() == "sessionChanged")
    session->publish(
        {Notify, key, i, values, session->host.chat.currentSessionId()});
  else
    session->publish({Notify, key, i, values});
  return -1;
}
// 只导出业务类直接声明的公开展示契约，不开放 QObject
// 基类、任意槽或对象指针调用。
int Session::expose(QObject *obj) {
  if (!obj)
    return 0;
  if (keys.contains(obj))
    return keys[obj];
  const int key = objects.size() + 1;
  keys[obj] = key;
  Export record;
  record.object = obj;
  objects.insert(key, record);
  connect(obj, &QObject::destroyed, this, [this, obj] { keys.remove(obj); });
  const auto *meta = obj->metaObject();
  List props, methods, layoutReads;
  auto *relay = new Relay(this, key);
  for (int i = meta->methodOffset(); i < meta->methodCount(); ++i) {
    auto m = meta->method(i);
    bool signal = m.methodType() == QMetaMethod::Signal;
    if (!signal && (m.access() != QMetaMethod::Public ||
                    m.methodType() != QMetaMethod::Method))
      continue;
    bool allowed = plain(m.returnMetaType());
    List names;
    for (auto arg : m.parameterNames())
      names.append(arg);
    for (int a = 0; a < m.parameterCount(); ++a)
      allowed &= plain(m.parameterMetaType(a));
    if (!allowed)
      continue;
    if (signal)
      QMetaObject::connect(obj, i, relay,
                           QObject::staticMetaObject.methodCount() + i,
                           Qt::DirectConnection);
    else
      record.methods.insert(i);
    methods.append(QVariant(
        List{i, m.methodSignature(), QByteArray(m.typeName()), signal, names}));
  }
  for (int i = meta->propertyOffset(); i < meta->propertyCount(); ++i) {
    auto p = meta->property(i);
    if (!p.isReadable())
      continue;
    bool ref = p.metaType().flags().testFlag(QMetaType::PointerToQObject);
    if (!ref && !plain(p.metaType()))
      continue;
    bool writable = p.isWritable() && !ref;
    if (writable)
      record.write.insert(i);
    record.read.insert(i);
    // 只合并固定对象的轻量展示字段。正文、审批及授权仍由各自的实时入口读取。
    const QByteArray name(p.name());
    if (!writable && !ref &&
        ((obj == &host.chat &&
          (name == "currentSessionId" || name == "currentProjectId" ||
           name == "currentWorkspaceId" || name == "previewMode" ||
           name == "designCaptureBusy")) ||
         (obj == host.chat.agent() &&
          (name == "busy" || name == "terminalAgent" || name == "stopping" ||
           name == "authenticating" || name == "account")) ||
         (obj == host.chat.messages() &&
          (name == "count" || name == "totalCount" || name == "hasOlder"))))
      layoutReads.append(i);
    props.append(
        QVariant(List{i, QByteArray(p.name()),
                      ref ? QByteArray("QObject*") : QByteArray(p.typeName()),
                      p.notifySignalIndex(), writable, ref}));
  }
  record.spec = {{"key", key}, {"props", props}, {"methods", methods}};
  if (layoutReads.size() > 1)
    record.spec["layoutReads"] = layoutReads;
  if (qobject_cast<ssh::RemoteWorkspace *>(obj))
    record.spec["remoteEditor"] = true;
  // 标明聊天输入工具栏的数据来源，桌面端不能按同名属性猜测其他插件的语义。
  if (obj == host.chat.agent())
    record.spec["agentControls"] = true;
  // 团队投影按通知发布，只允许桌面端在同一次分发内复用。
  if (obj == host.chat.teamRuntime())
    record.spec["teamProjection"] = true;
  if (obj == host.chat.plugins())
    record.spec["panels"] = true;
  if (obj == &host.chat)
    record.spec["session"] = host.chat.currentSessionId();
  if (auto *model = qobject_cast<QAbstractListModel *>(obj)) {
    Map roles;
    const auto mapping = model->roleNames();
    for (auto it = mapping.begin(); it != mapping.end(); ++it)
      roles[QString::number(it.key())] = it.value();
    record.spec["roles"] = roles;
    record.spec["count"] = model->rowCount();
    // 选区索引只需要消息标识。随结构变更批量传送，避免读取所有历史正文。
    auto ids = [messages = qobject_cast<MessageListModel *>(model)](int first,
                                                                    int last) {
      QStringList result;
      if (messages)
        for (int row = first; row <= last; ++row)
          result.append(
              messages->data(messages->index(row), MessageListModel::IdRole)
                  .toString());
      return result;
    };
    if (obj == host.chat.messages()) {
      record.spec["identityRole"] = int(MessageListModel::IdRole);
      record.spec["identities"] = ids(0, model->rowCount() - 1);
    }
    connect(model, &QAbstractItemModel::dataChanged, this,
            [this, key, ids](const QModelIndex &a, const QModelIndex &b,
                             const QList<int> &roles) {
              List changed;
              for (int role : roles)
                changed.append(role);
              publish(
                  {ModelChange, key, 0, a.row(), b.row(), changed,
                   roles.isEmpty() || roles.contains(MessageListModel::IdRole)
                       ? ids(a.row(), b.row())
                       : QStringList{}});
            });
    connect(model, &QAbstractItemModel::rowsInserted, this,
            [this, key, ids](auto, int a, int b) {
              publish({ModelChange, key, 1, a, b, ids(a, b)});
            });
    connect(model, &QAbstractItemModel::rowsRemoved, this,
            [this, key](auto, int a, int b) {
              publish({ModelChange, key, 2, a, b});
            });
    auto reset = [this, model, key, ids] {
      publish({ModelChange, key, 3, model->rowCount(),
               ids(0, model->rowCount() - 1)});
    };
    connect(model, &QAbstractItemModel::modelReset, this, reset);
    connect(model, &QAbstractItemModel::rowsMoved, this, reset);
    connect(model, &QAbstractItemModel::layoutChanged, this, reset);
  }
  objects[key] = record;
  return key;
}
// 处理 CLI 到窗口的反向请求。窗口可能在处理命令期间读取项目属性，
// 仅响应同一条连接上的同步读取与调用，不嵌套运行主事件循环。
Map Session::desktopCall(const QString &name, const Map &params) {
  if (calling || !registered || !send(*socket, {DesktopCall, name, params}))
    return {};
  QScopedValueRollback busy(calling, true);
  QDeadlineTimer deadline(10000);
  while (!deadline.hasExpired()) {
    auto r = take(*socket);
    if (r.isEmpty()) {
      if (!socket->waitForReadyRead(deadline.remainingTime()))
        break;
    } else if (r[0] == DesktopReply) {
      // 回执可能与下一条属性查询在同一批字节中到达。等待期间已消费 readyRead，
      // 返回事件循环后必须主动排空余帧，否则桌面会一直等待至超时。
      QTimer::singleShot(0, this, &Session::drain);
      return r.value(1).toMap();
    }
    else if (!send(*socket, answer(r)))
      break;
  }
  socket->abort();
  return {};
}
QVariant Session::execute(const List &r) {
  const int op = r.value(0).toInt(), key = r.value(1).toInt(),
            i = r.value(2).toInt();
  if (op == Register && !registered) {
    auto catalog = r.value(1).toMap();
    if (catalog.size() > 512)
      return false;
    for (auto it = catalog.begin(); it != catalog.end(); ++it) {
      auto name = it.key();
      if (host.hasMethod(name))
        continue;
      auto spec = it.value().toMap();
      host.addTyped(
          name, spec["description"].toString(),
          QJsonObject::fromVariantMap(spec["types"].toMap()),
          [name](const QJsonObject &input, QString *error) {
            auto session = current;
            auto reply = session
                             ? session->desktopCall(name, input.toVariantMap())
                             : Map{};
            *error =
                reply.isEmpty()
                    ? QStringLiteral("桌面未连接或结果未知，请核对后再操作。")
                    : reply["error"].toString();
            return QJsonObject::fromVariantMap(reply["result"].toMap());
          });
    }
    registered = true;
    return true;
  }
  const auto entry = objects.value(key);
  auto *obj = entry.object.data();
  if (!obj)
    return {};
  auto *meta = obj->metaObject();
  if (op == Describe)
    return entry.spec;
  if (op == Read && entry.read.contains(i)) {
    // 新客户端显式请求才返回同一对象的快照，旧客户端仍收到原始单值。
    if (r.size() == 4 && r[3].toBool()) {
      const auto group = entry.spec.value("layoutReads").toList();
      if (group.contains(i)) {
        List values;
        for (const auto &index : group)
          values.append(meta->property(index.toInt()).read(obj));
        return values;
      }
    }
    const auto p = meta->property(i);
    auto v = p.read(obj);
    if (p.metaType().flags().testFlag(QMetaType::PointerToQObject))
      return expose(v.value<QObject *>());
    return v;
  }
  // 桌面尚未消费外部切换通知时，旧输入不能落到新会话。拒绝而不重放。
  if ((op == Write || (op == Invoke && entry.methods.contains(i) &&
                       !meta->method(i).isConst())) &&
      (obj == &host.chat || obj == host.chat.agent() ||
       obj == host.chat.messages()) &&
      (r.size() != 5 || r[4].toString() != host.chat.currentSessionId())) {
    qWarning() << "已拒绝会话切换前发出的过期操作。";
    return {};
  }
  if (op == Write && entry.write.contains(i)) {
    const auto p = meta->property(i);
    auto v = r.value(3);
    return v.convert(p.metaType()) && p.write(obj, v);
  }
  if (op == Editor) {
    if (auto *remote = qobject_cast<ssh::RemoteWorkspace *>(obj))
      remote->editorState(r.value(2).toString(), r.value(3).toInt(),
                          r.value(4).toBool());
    return {};
  }
  if (op == Panel && obj == host.chat.plugins()) {
    QString error;
    auto *manager = qobject_cast<plugins::Manager *>(obj);
    if (!manager)
      return {};
    auto manifest = manager->authorized(r.value(2).toString(),
                                        r.value(3).toString(), &error);
    return Map{{"manifest", manifest.toVariantMap()}, {"error", error}};
  }
  if ((op == Selection || op == Rows) && obj == host.chat.messages()) {
    auto *model = host.chat.messages();
    if (i < 0 || i >= model->rowCount() ||
        r.last().toString() !=
            model->data(model->index(i), MessageListModel::IdRole).toString())
      return {};
  }
  if (op == Selection && obj == host.chat.messages()) {
    auto *m = host.chat.messages();
    if (i >= 0 && i < m->rowCount())
      return r.value(3).toBool() ? m->selectionBlockKeys(i)
                                 : m->selectionBlocks(i);
  }
  if (op == Rows) {
    auto *m = qobject_cast<QAbstractListModel *>(obj);
    if (!m || i < 0 || i >= m->rowCount())
      return {};
    Map row;
    for (int role : m->roleNames().keys())
      row[QString::number(role)] = m->data(m->index(i), role);
    return row;
  }
  if (op != Invoke || !entry.methods.contains(i))
    return {};
  const auto m = meta->method(i);
  auto values = r.value(3).toList();
  if (values.size() != m.parameterCount())
    return {};
  QVariant result;
  if (m.returnType() != QMetaType::Void)
    result = QVariant(m.returnMetaType());
  QList<void *> args{result.data()};
  for (int j = 0; j < values.size(); ++j) {
    auto &v = values[j];
    if (m.parameterType(j) == QMetaType::QImage)
      v = QImage::fromData(v.toByteArray(), "PNG");
    if (!v.convert(m.parameterMetaType(j)))
      return {};
    args.append(v.data());
  }
  // 仅使用已登记的原始方法和精确的 Qt 参数类型，业务校验仍在原控制器内执行。
  QMetaObject::metacall(obj, QMetaObject::InvokeMetaMethod, i, args.data());
  return result;
}
void Session::drain() {
  if (serving || calling)
    return;
  QScopedValueRollback active(serving, true);
  while (socket->state() == QLocalSocket::ConnectedState) {
    auto r = take(*socket);
    if (r.isEmpty())
      break;
    if (!send(*socket, answer(r)))
      break;
  }
}
Session::Session(control::Host &h, QLocalSocket *s, QObject *directory,
                 QObject *monitor)
    : QObject(&h), host(h), socket(s) {
  socket->setParent(this);
  current = this;
  QCoreApplication::instance()->setProperty("desktopAttached", true);
  connect(socket, &QLocalSocket::disconnected, this, [this] {
    current = nullptr;
    host.chat.flush();
    QCoreApplication::instance()->setProperty("desktopAttached", false);
  });
  auto root = expose(&h.chat);
  objects[root].spec["directory"] = expose(directory);
  objects[root].spec["prFollow"] = expose(monitor);
  connect(socket, &QLocalSocket::readyRead, this, &Session::drain);
  connect(socket, &QLocalSocket::disconnected, this, &QObject::deleteLater);
}
} // namespace
bool projectBlocked() {
  if (!current)
    return false;
  // 在真实窗口上检查模态保护，窗口未就绪、超时或未知结果均禁止操作。
  // 等待响应期间可能收到窗口发起的切换，原 CLI 校验不能沿用到新目标。
  const auto session = current;
  auto &chat = session->host.chat;
  const auto context = [&chat] {
    return List{chat.currentProjectId(), chat.currentWorkspaceId(),
                chat.currentSessionId(), chat.previewMode()};
  };
  const auto before = context();
  const auto reply = session->desktopCall({}, {}).value("result").toMap();
  return !session || current != session || context() != before ||
         reply.value("blocked", true).toBool();
}
bool serve(control::Host &host) {
  control::registerProjectActions(host);
  auto *server = new QLocalServer(&host);
  server->setSocketOptions(QLocalServer::UserAccessOption);
  const auto name =
      "pini-display-" + QUuid::createUuid().toString(QUuid::WithoutBraces);
  if (!server->listen(name))
    return false;
  auto *directory = new teams::TeamDirectory(server);
  directory->setProjects(host.chat.projects());
  auto *monitor = new PrFollow(server);
  monitor->bindRuntime(&host.chat);
  const auto token = QUuid::createUuid().toRfc4122().toHex() +
                     QUuid::createUuid().toRfc4122().toHex();
  auto live = std::make_shared<QPointer<QLocalSocket>>();
  QObject::connect(server, &QLocalServer::newConnection, server, [=, &host] {
    while (auto *s = server->nextPendingConnection()) {
      if (server->children().size() > 32) {
        s->abort();
        s->deleteLater();
        continue;
      }
      s->setParent(server);
      s->setReadBufferSize(limit + 4);
      QTimer::singleShot(3000, s, [s, server] {
        if (s->parent() == server)
          s->abort();
      });
      QObject::connect(s, &QLocalSocket::disconnected, s,
                       &QObject::deleteLater);
      QObject::connect(
          s, &QLocalSocket::readyRead, server,
          [s, token, &host, directory, monitor, live, server] {
            if (s->parent() != server || s->bytesAvailable() < token.size())
              return;
            if (s->read(token.size()) != token || *live) {
              s->abort();
              return;
            }
            QObject::disconnect(s, &QLocalSocket::disconnected, s,
                                &QObject::deleteLater);
            *live = s;
            auto *session = new Session(host, s, directory, monitor);
            send(*s, {0, true});
            session->drain();
          });
    }
  });
  QSaveFile file(descriptor());
  const auto bytes =
      QJsonDocument(QJsonObject{{"protocol", 1},
                                {"socket", name},
                                {"secret", QString::fromLatin1(token)}})
          .toJson();
  if (QFileInfo(descriptor()).isSymLink() || !file.open(QIODevice::WriteOnly) ||
      !file.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner) ||
      file.write(bytes) != bytes.size() || !file.commit())
    return false;
  QObject::connect(server, &QObject::destroyed,
                   [] { QFile::remove(descriptor()); });
  return true;
}
} // namespace exagent::runtime::desktop
