#pragma once
#include "trigger_store.h"
#include "plugins/workbench_control/control_host.h"
#include <QObject>
#include <QTimer>
#include <QSet>
namespace exagent::teams { class TeamRuntime; }
namespace exagent::teams::orchestration {
class TriggerIngress;
class TriggerRouter final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantMap data READ data NOTIFY changed)
    Q_PROPERTY(QString error READ error NOTIFY changed)
public:
    TriggerRouter(TeamRuntime &,control::Host &);
    QVariantMap data() const {return m_data.toVariantMap();}
    QString error() const {return m_error;}
    Q_INVOKABLE bool save(const QVariantMap &record,int expectedRevision);
    Q_INVOKABLE QVariantMap receive(const QString &trigger,const QVariantMap &event);
    Q_INVOKABLE bool takeOver(const QString &route,int state);
    Q_INVOKABLE bool resolve(const QString &event,const QString &object);
    Q_INVOKABLE void reload();
    Q_INVOKABLE QVariantMap preview(const QString &session,const QString &message);
    Q_INVOKABLE QVariantMap apply(const QString &token);
    void alertSource(const QString &);
    QVariantMap sourceStatus(const QString &trigger,const QString &event);
    Q_INVOKABLE QVariantMap configureOutlet(const QString &session,const QString &id,int revision,int outlet,int document,const QString &target,bool apply);
    Q_INVOKABLE QVariantMap overview(const QString &session);
    Q_INVOKABLE QVariantMap openRoute(const QString &session,const QString &route);
    Q_INVOKABLE bool acknowledge(const QString &event,const QString &note);
signals:
    void changed();
    void deliveryAlert(QString session,QString run,QString reason);
    void conversationOpened();
private:
    bool write(const std::function<bool(QJsonObject &,QString *)> &);
    bool authorize(const QJsonObject &,QString *);
    bool resultReadable(const QJsonObject &,QString *);
    bool sessionMatches(const QJsonObject &,const QJsonObject &,QString *);
    QString conversation(const QJsonObject &,const QString &,QString *);
    bool input(const ChatSession &,int,QString &,QString *);
    QJsonObject proposalContext(const QString &,QString *);
    QVariantList deliveryTargets(const QJsonObject &);
    void deliver(QJsonObject,int attempt=0);
    void retryDue();
    void receipt(const QString &,int,const QString &,int attempt=0);
    void pump();
    TriggerIngress *m_ingress=nullptr;
    TeamRuntime &m_runtime;
    control::Host &m_host;
    TriggerStore m_store;
    QJsonObject m_data;
    QString m_error;
    QTimer m_timer;
    QSet<QString> m_dispatchSessions;
    QHash<QString,QDateTime> m_scheduleRetry;
    QHash<QString,QJsonObject> m_proposals;
    bool m_recovered=false;
};
}
