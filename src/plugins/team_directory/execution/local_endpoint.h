#pragma once
#include <QHash>
#include <QMutex>
#include <QString>
namespace exagent::teams {
// 执行端指 Pini/Agent 客户端执行实例，不是 Shell/PTY 或 SSH 主机。
enum class EndpointState : int { Disabled = 0, Ready = 1, Paused = 2 };
struct LocalEndpoint {
    QString id, instanceId, name;
    EndpointState state = EndpointState::Disabled;
    int capacity = 1;
};
// 一个本地执行端可以关联多个团队中的任职成员，权限不得求并集。
struct EndpointAssignment {
    QString id, endpointId, memberId;
    EndpointState state = EndpointState::Disabled;
};
struct EndpointLease {
    QString endpointId, assignmentId, dispatchId, token, instanceId;
    bool operator==(const EndpointLease &) const = default;
};
class LocalEndpointArbiter {
  public:
    bool acquire(const LocalEndpoint &, const EndpointAssignment &, const QString &dispatchId,
                 EndpointLease *, QString *error);
    bool release(const EndpointLease &, QString *error);
    bool occupied(const QString &endpointId) const;

  private:
    mutable QMutex m_mutex;
    QHash<QString, EndpointLease> m_leases;
};
} // namespace exagent::teams
