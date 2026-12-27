#pragma once
#include "infrastructure/ipc/rpc_channel.h"
#include "agent/engine.h"
#include <QHash>
#include <QPointer>

namespace exagent {
class ServiceWorker final : public QObject {
    Q_OBJECT
public:
    ServiceWorker(QString socketName, QString token, bool agentMode, QObject *parent = nullptr, agent::Engine *runtime = nullptr);
private:
    agent::Engine *m_agent = nullptr;
    bool publishEvent(const QString &method, QJsonObject payload);
    void drainAgent();
    struct Task {
        QString conversationId, blockId, title;
        int step = 0, revision = 0;
        ipc::TaskState state = ipc::TaskState::Running;
        bool created = false, finished = false;
    };
    struct Event { QString method; QJsonObject payload; qint64 sequence; };
    void connectSocket();
    void reconnect();
    void stopDetachedAgent(const QString &reason);
    void request(const QString &id, const QString &method, const QJsonObject &params);
    void tick();
    bool publish(const QString &method, const QString &taskId, Task &task, const QJsonObject &data);
    void replay();
    bool resume(qint64 after);
    QString m_socketName, m_token, m_epoch, m_hello;
    QPointer<ipc::RpcChannel> m_channel;
    QTimer m_retry, m_tick, m_agentDeadline;
#ifdef Q_OS_UNIX
    qint64 m_agentOwner = 0;
#endif
    QHash<QString, Task> m_tasks;
    QList<Event> m_history;
    // 重放会回退发送游标，最高已发送序号只在真正进入通信队列后推进。
    qint64 m_sequence = 0, m_acknowledged = 0, m_lastSent = 0, m_highestSent = 0;
    int m_attempts = 0;
    bool m_ready = false, m_closing = false;
};
int runServiceWorker(int argc, char **argv);
}
