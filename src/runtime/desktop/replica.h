#pragma once
#include "plugins/workspace_editor/editor_document.h"
#include "wire.h"
#include <QAbstractListModel>
#include <QAccessible>
#include <QBuffer>
#include <QCache>
#include <QClipboard>
#include <QFileInfo>
#include <QGuiApplication>
#include <QImage>
#include <QPointer>
#include <QQmlEngine>
#include <QStandardPaths>
#include <QtCore/private/qmetaobjectbuilder_p.h>

namespace exagent::runtime::desktop {
struct Link {
  virtual QVariant request(const List &) = 0;
  virtual QObject *resolve(int) = 0;
  virtual ~Link() = default;
};
class Replica {
public:
  Replica(Link &l, const Map &schema, const QMetaObject *base)
      : link(l), id(schema["key"].toInt()) {
    QMetaObjectBuilder b;
    b.setClassName("PiniView" + QByteArray::number(id));
    b.setSuperClass(base);
    // 客户端只映射宿主公布的信号与方法，信号必须排在普通方法前。
    const auto api = schema["methods"].toList();
    for (bool signal : {true, false})
      for (const auto &v : api) {
        auto m = v.toList();
        if (m[3].toBool() != signal)
          continue;
        auto builder =
            signal ? b.addSignal(m[1].toByteArray())
                   : b.addMethod(m[1].toByteArray(), m[2].toByteArray());
        builder.setAccess(QMetaMethod::Public);
        QList<QByteArray> names;
        for (auto n : m[4].toList())
          names.append(n.toByteArray());
        builder.setParameterNames(names);
        if (signal)
          notifications[m[0].toInt()] = builder.index();
        methods.append(m[0].toInt());
      }
    for (const auto &v : schema["props"].toList()) {
      auto p = v.toList();
      auto prop = b.addProperty(p[1].toByteArray(), p[2].toByteArray(),
                                notifications.value(p[3].toInt(), -1));
      prop.setWritable(p[4].toBool());
      if (p[3].toInt() < 0 && !p[4].toBool())
        prop.setConstant(true);
      props.append(p[0].toInt());
      if (p[5].toBool())
        references.insert(prop.index());
    }
    for (auto name : {"directory", "prFollow"})
      if (schema.contains(name)) {
        auto p = b.addProperty(name, "QObject*");
        p.setConstant(true);
        p.setWritable(false);
        refs[p.index()] = schema[name].toInt();
        props.append(-1);
      }
    if (schema["remoteEditor"].toBool()) {
      auto mirror = b.indexOfProperty("mirror");
      auto prop = b.addProperty("document", "QObject*");
      prop.setWritable(false);
      prop.setNotifySignal(b.property(mirror).notifySignal());
      props.append(-2);
      mirrorIndex = props[mirror];
      b.addMethod("refreshEditorAccessibility(QObject*)", "void")
          .setAccess(QMetaMethod::Public);
      methods.append(-2);
    }
    meta = b.toMetaObject();
  }
  virtual ~Replica() {
    delete editor;
    free(meta);
  }
  int mirrorIndex = -1;
  QPointer<EditorDocument> editor;
  QObject *document() {
    auto path = link.request({Read, id, mirrorIndex}).toString();
    if (editor && editor->path() == path) {
      editor->checkExternal();
      return editor;
    }
    if (editor) {
      editor->deleteLater();
      editor = nullptr;
    }
    if (path.isEmpty())
      return nullptr;
    auto root =
        QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) +
        "/ssh/files/";
    QFile file(path);
    if (!path.startsWith(root) || QFileInfo(path).canonicalFilePath() != path ||
        !file.open(QIODevice::ReadOnly) || file.size() > 131072)
      return nullptr;
    auto bytes = file.read(131073);
    if (file.error() != QFile::NoError || bytes.size() > 131072)
      return nullptr;
    editor = new EditorDocument(path, bytes, false, object());
    auto update = [this, path, doc = editor](bool saved) {
      if (doc && doc == editor)
        link.request({Editor, id, path, doc->state(), saved});
    };
    QObject::connect(editor, &EditorDocument::stateChanged, object(),
                     [update] { update(false); });
    QObject::connect(editor, &EditorDocument::saved, object(),
                     [update] { update(true); });
    update(false);
    return editor;
  }
  virtual QObject *object() = 0;
  virtual void modelChange(const List &) {}
  void notify(int signal, List values) {
    if (!notifications.contains(signal))
      return;
    auto idx = notifications[signal];
    const auto m = meta->method(meta->methodOffset() + idx);
    QList<void *> args{nullptr};
    for (int j = 0; j < m.parameterCount(); ++j) {
      if (j >= values.size() || !values[j].convert(m.parameterMetaType(j)))
        return;
      args.append(values[j].data());
    }
    QMetaObject::activate(object(), meta, idx, args.data());
  }
  static void assign(QMetaType type, void *dest, QVariant v) {
    if (!dest || type.id() == QMetaType::Void)
      return;
    bool valid = v.convert(type);
    type.destruct(dest);
    type.construct(dest, valid ? v.constData() : nullptr);
  }
  int dispatch(QMetaObject::Call c, int i, void **args) {
    if (i < 0)
      return i;
    if (c == QMetaObject::InvokeMetaMethod && i < methods.size()) {
      const auto m = meta->method(meta->methodOffset() + i);
      if (m.methodType() == QMetaMethod::Signal)
        return -1;
      if (methods[i] == -2) {
        auto *doc = *static_cast<QObject **>(args[1]);
        if (doc && doc->parent())
          if (auto *ax = QAccessible::queryAccessibleInterface(doc->parent()))
            QAccessible::deleteAccessibleInterface(QAccessible::uniqueId(ax));
        return -1;
      }
      List params;
      for (int j = 0; j < m.parameterCount(); ++j) {
        QVariant v(m.parameterMetaType(j), args[j + 1]);
        if (v.typeId() == QMetaType::QImage) {
          QBuffer buf;
          buf.open(QIODevice::WriteOnly);
          v.value<QImage>().save(&buf, "PNG");
          v = buf.data();
        }
        params.append(v);
      }
      if (id == 1 && m.name() == "copyText")
        QGuiApplication::clipboard()->setText(params.value(0).toString());
      else
        assign(m.returnMetaType(), args[0],
               link.request({Invoke, id, methods[i], params}));
      return -1;
    }
    if (i >= props.size())
      return i;
    if (c == QMetaObject::ReadProperty) {
      if (props[i] == -2) {
        *static_cast<QObject **>(args[0]) = document();
        return -1;
      }
      if (refs.contains(i) || references.contains(i)) {
        if (!refs.contains(i) ||
            !meta->property(meta->propertyOffset() + i).isConstant())
          refs[i] = link.request({Read, id, props[i]}).toInt();
        *static_cast<QObject **>(args[0]) = link.resolve(refs[i]);
      } else
        assign(meta->property(meta->propertyOffset() + i).metaType(), args[0],
               link.request({Read, id, props[i]}));
      return -1;
    }
    if (c == QMetaObject::WriteProperty) {
      auto p = meta->property(meta->propertyOffset() + i);
      if (p.isWritable())
        link.request({Write, id, props[i], QVariant(p.metaType(), args[0])});
      return -1;
    }
    return i;
  }
  Link &link;
  int id;
  QMetaObject *meta;
  QHash<int, int> notifications, refs;
  QList<int> methods, props;
  QSet<int> references;
};
template <class Base> class Mirror : public Base, public Replica {
public:
  Mirror(Link &l, const Map &schema)
      : Base(), Replica(l, schema, &Base::staticMetaObject) {}
  QObject *object() override { return this; }
  const QMetaObject *metaObject() const override { return meta; }
  int qt_metacall(QMetaObject::Call c, int index, void **args) override {
    return dispatch(c, Base::qt_metacall(c, index, args), args);
  }
};
class RowsView final : public Mirror<QAbstractListModel> {
public:
  RowsView(Link &l, const Map &schema)
      : Mirror(l, schema), count(schema["count"].toInt()) {
    identityRole = schema.value("identityRole", -1).toInt();
    ids = schema["identities"].toStringList();
    auto r = schema["roles"].toMap();
    for (auto it = r.begin(); it != r.end(); ++it)
      roles[it.key().toInt()] = it.value().toByteArray();
  }
  int rowCount(const QModelIndex &parent = {}) const override {
    return parent.isValid() ? 0 : count;
  }
  QHash<int, QByteArray> roleNames() const override { return roles; }
  QVariant data(const QModelIndex &idx, int role) const override {
    if (!idx.isValid() || idx.row() >= count)
      return {};
    int row = idx.row();
    if (role == identityRole)
      return ids.value(row);
    if (role == Qt::UserRole + 100 || role == Qt::UserRole + 101)
      return link.request(
          {Selection, id, row, role == Qt::UserRole + 101, ids.value(row)});
    if (!roles.contains(role))
      return {};
    // 只在委托实际读取时取回一行，避免历史会话一次性过桥。
    if (!cache.contains(row))
      cache.insert(
          row, new Map(link.request({Rows, id, row, ids.value(row)}).toMap()));
    return cache.object(row)->value(QString::number(role));
  }
  void modelChange(const List &r) override {
    int a = r.value(3).toInt(), b = r.value(4).toInt();
    switch (r[2].toInt()) {
    case 0: {
      if (a < 0 || b >= count || b < a)
        return;
      for (int row = a; row <= b; ++row)
        cache.remove(row);
      const auto updates = r.value(6).toStringList();
      for (int i = 0; i < updates.size() && a + i < ids.size(); ++i)
        ids[a + i] = updates[i];
      QList<int> changed;
      for (auto role : r.value(5).toList())
        changed.append(role.toInt());
      emit dataChanged(index(a), index(b), changed);
      break;
    }
    case 1:
      beginInsertRows({}, a, b);
      cache.clear();
      if (identityRole >= 0) {
        auto inserted = r.value(5).toStringList();
        ids = ids.mid(0, a) + inserted + ids.mid(a);
      }
      count += b - a + 1;
      endInsertRows();
      break;
    case 2:
      beginRemoveRows({}, a, b);
      cache.clear();
      if (identityRole >= 0)
        ids.remove(a, b - a + 1);
      count -= b - a + 1;
      endRemoveRows();
      break;
    default:
      beginResetModel();
      cache.clear();
      ids = r.value(4).toStringList();
      count = a;
      endResetModel();
    }
  }
  QStringList ids;
  int identityRole = -1;
  int count;
  QHash<int, QByteArray> roles;
  mutable QCache<int, Map> cache{64};
};
} // namespace exagent::runtime::desktop
