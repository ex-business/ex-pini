#include "local_endpoint.h"
#include <QMutexLocker>
#include <QUuid>
namespace exagent::teams {
bool LocalEndpointArbiter::acquire(const LocalEndpoint &endpoint, const EndpointAssignment &assignment,
                                   const QString &dispatchId, EndpointLease *lease, QString *error,
                                   const ReadLeaseScope &read) {
    if (error)
        error->clear();
    auto fail = [error](const QString &reason) {
        if (error)
            *error = reason;
        return false;
    };
    if (!lease || endpoint.id.isEmpty() || endpoint.instanceId.isEmpty() || assignment.id.isEmpty() ||
        assignment.memberId.isEmpty() || assignment.endpointId != endpoint.id || dispatchId.isEmpty())
        return fail(QStringLiteral("本地执行节点任职或派发标识无效。"));
    if (endpoint.state != EndpointState::Ready || assignment.state != EndpointState::Ready)
        return fail(QStringLiteral("本地执行节点或任职绑定未就绪。"));
    QMutexLocker lock(&m_mutex);
    // 按 Pini 执行实例核对额度，同任职不同时占用同一模型上下文。
    int occupied = 0, shared = 0;
    for (const auto &current : m_leases) {
        if (current.dispatchId == dispatchId ||
            ((current.assignmentId == assignment.id || current.memberId == assignment.memberId) &&
             (current.assignmentId != assignment.id || ++shared > 1 || !current.read.independent(read))))
            return fail(QStringLiteral("此任职或派发已有活动执行上下文。"));
        if (current.instanceId == endpoint.instanceId)
            ++occupied;
    }
    if (endpoint.capacity < 1 || endpoint.capacity > 16 || occupied >= endpoint.capacity)
        return fail(QStringLiteral("本地执行实例并发额度已满，请排队等待。"));
    EndpointLease next{endpoint.id, assignment.id, dispatchId,
                       QUuid::createUuid().toString(QUuid::WithoutBraces), endpoint.instanceId, assignment.memberId, read};
    m_leases.insert(next.token, next);
    *lease = next;
    return true;
}
bool LocalEndpointArbiter::release(const EndpointLease &lease, QString *error) {
    if (error)
        error->clear();
    QMutexLocker lock(&m_mutex);
    for (auto it = m_leases.begin(); it != m_leases.end(); ++it) {
        const auto &current = it.value();
        if (current.endpointId == lease.endpointId && current.assignmentId == lease.assignmentId &&
            current.dispatchId == lease.dispatchId && current.instanceId == lease.instanceId &&
            !lease.token.isEmpty() && current.token == lease.token) {
            m_leases.erase(it);
            return true;
        }
    }
    // 旧任务完成通知不得释放后来获得执行额度的新任务。
    if (error)
        *error = QStringLiteral("本地执行节点租约已过期或不属于此派发。");
    return false;
}
bool LocalEndpointArbiter::occupied(const QString &instanceId) const {
    QMutexLocker lock(&m_mutex);
    for (const auto &lease : m_leases)
        if (lease.instanceId == instanceId)
            return true;
    return false;
}
} // namespace exagent::teams
