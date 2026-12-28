#pragma once
#include <QHash>
#include <QMutex>
#include <QSet>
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
// 空范围表示独占。双只读必须有不同授权、会话及经物理目录身份核对的独立项目。
struct ReadLeaseScope {
    QString project, workspace, grant, session, path, authority;
    QSet<QString> ancestors;
    bool operator==(const ReadLeaseScope &) const = default;
    bool independent(const ReadLeaseScope &other) const {
        return !authority.isEmpty() && !other.authority.isEmpty() &&
               project != other.project && workspace != other.workspace &&
               grant != other.grant && session != other.session &&
               !ancestors.contains(other.path) && !other.ancestors.contains(path);
    }
};
struct EndpointLease {
    QString endpointId, assignmentId, dispatchId, token, instanceId;
    QString memberId;
    ReadLeaseScope read;
    bool operator==(const EndpointLease &) const = default;
};
class LocalEndpointArbiter {
  public:
    bool acquire(const LocalEndpoint &, const EndpointAssignment &, const QString &dispatchId,
                 EndpointLease *, QString *error, const ReadLeaseScope &read = {});
    bool release(const EndpointLease &, QString *error);
    bool occupied(const QString &endpointId) const;

  private:
    mutable QMutex m_mutex;
    QHash<QString, EndpointLease> m_leases;
};
} // namespace exagent::teams
