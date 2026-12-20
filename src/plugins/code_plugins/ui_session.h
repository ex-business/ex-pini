#pragma once
#include <QElapsedTimer>
#include <functional>
#include <QJsonObject>
#include <QObject>
#include <QPointer>
#include <QQuickWebEngineProfile>
namespace exagent::plugins {
// 浏览器仅在桌面创建。包授权和实际能力请求必须交由持锁宿主重新校验。
class ViewClient final : public QObject {
  Q_OBJECT
  Q_PROPERTY(QString viewError READ viewError NOTIFY changed)
public:
  explicit ViewClient(QObject *service, std::function<QVariantMap(QString, QString)> check);
  QJsonObject authorized(const QString &, const QString &, QString *) const;
  Q_INVOKABLE QVariantMap operate(const QString &, const QVariantMap & = {});
  Q_INVOKABLE QObject *createView(const QString &,const QString &,const QString &);
  QString viewError() const {return m_viewError;}
signals:
  void changed();
  void codeRequestChanged(QString id);
private:
  QPointer<QObject> service;
  QString m_viewError;
  std::function<QVariantMap(QString, QString)> check;
};
void registerPluginScheme();
class UiBridge final : public QObject {
  Q_OBJECT
public:
  UiBridge(ViewClient &, QString id, QString hash, QObject *parent);
  Q_INVOKABLE void post(const QString &message);
  void close();
signals:
  void completed(QString message);

private:
  ViewClient &m_manager;
  QString m_id, m_hash;
  QHash<QString, QString> m_pending;
  bool m_active = true;
  QElapsedTimer m_rate;
  int m_count = 0;
};
class UiSession final : public QObject {
  Q_OBJECT
  Q_PROPERTY(QQuickWebEngineProfile *profile READ profile CONSTANT)
  Q_PROPERTY(QObject *bridge READ bridge CONSTANT)
  Q_PROPERTY(QUrl url READ url NOTIFY revoked)
  Q_PROPERTY(QString bootstrap READ bootstrap CONSTANT)
public:
  UiSession(ViewClient &, QString id, QString hash, QJsonObject manifest,
            QString entry);
  QQuickWebEngineProfile *profile() const { return m_profile; }
  QObject *bridge() const { return m_bridge.data(); }
  QUrl url() const { return m_url; }
  QString bootstrap() const;
  Q_INVOKABLE bool permits(const QUrl &) const;
  Q_INVOKABLE void close();
  Q_INVOKABLE void release();
  Q_INVOKABLE void renderer(qint64 pid);
  bool active() const { return m_active; }
signals:
  void revoked();

private:
  class Handler;
  Handler *m_handler;
  QQuickWebEngineProfile *m_profile;
  QPointer<UiBridge> m_bridge;
  QUrl m_url;
  bool m_active = true;
  qint64 m_renderer = 0;
};
} // namespace exagent::plugins
