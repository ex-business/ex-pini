#pragma once
#include "codex_account.h"
#include <QJsonObject>
#include <QTimer>
#include <QElapsedTimer>
namespace exagent::codex {
// app-server 通过独占子进程管道传递逐行 JSON；stderr 不进入聊天或协议日志。
class Connection final : public QObject {
    Q_OBJECT
public:
    explicit Connection(QObject *parent = nullptr);
    ~Connection() override;
    void start(Account account, const QString &cwd, const QString &home = {}, bool teamMode = false);
    void park(QObject *engine, const QJsonObject &scope, const QString &run, const QString &turn, int sequence, int limits);
    static Connection *take(QObject *engine, const QJsonObject &scope, const QString &previous,
                            int &sequence, QString &lastTurn, QJsonObject &verifiedOptions);
    qint64 processId() const { return m_process.processId(); }
    bool closeBeforeDispatch();
    bool send(const QJsonObject &frame);
signals:
    void ready();
    void frame(QJsonObject message);
    void failure(QString reason);

private:
    void readFrames();
    void idleFrame(const QJsonObject &message);
    void discard();
    // 空闲连接只属于原引擎，只能由相同授权的原线程独占借用。
    enum class Idle : int { Active = 0, Checking = 1, Ready = 2, Closing = 3 };
    Idle m_idle = Idle::Active;
    QElapsedTimer m_parked;
    QTimer m_expiry;
    QJsonObject m_scope;
    QString m_run, m_turn;
    int m_sequence = 0, m_limits = -1;
    QProcess m_process;
    QByteArray m_buffer;
};
}
