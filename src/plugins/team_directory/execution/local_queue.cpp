#include "local_queue.h"
#include <QJsonArray>
#include <QMutexLocker>
namespace exagent::teams {
namespace {
bool sameExecution(const ExecutionSnapshot &before, const ExecutionSnapshot &after) {
    if (before.model.adapter != after.model.adapter || before.model.modelId != after.model.modelId ||
        before.model.credentialRef != after.model.credentialRef ||
        before.allowedTools != after.allowedTools || before.skills.size() != after.skills.size())
        return false;
    for (qsizetype i = 0; i < before.skills.size(); ++i) {
        const auto &a = before.skills[i], &b = after.skills[i];
        if (a.id != b.id || a.version != b.version || a.digest != b.digest)
            return false;
    }
    return true;
}
} // namespace

bool LocalTaskQueue::enqueue(const QueuedLocalTask &task, QString *error) {
    if (error)
        error->clear();
    auto fail = [error](const QString &reason) {
        if (error)
            *error = reason;
        return false;
    };
    if (task.taskId.isEmpty() || task.dispatchId.isEmpty() || task.projectId.isEmpty() ||
        task.workspaceId.isEmpty() || task.prompt.trimmed().isEmpty() || task.prompt.size() > 8192 ||
        task.prompt.contains(QChar::Null) || task.context.projectId != task.projectId ||
        task.context.workspaceId != task.workspaceId || task.context.endpoint.instanceId.isEmpty() ||
        task.context.assignment.id.isEmpty() ||
        task.context.endpoint.id != task.context.assignment.endpointId || !task.context.access.allowed())
        return fail(QStringLiteral("本地执行节点排队任务缺少有效上下文。"));
    QMutexLocker lock(&m_mutex);
    if (m_dispatches.contains(task.dispatchId))
        return fail(QStringLiteral("此派发已在本地执行节点队列中。"));
    if (m_dispatches.size() >= 128)
        return fail(QStringLiteral("本地执行节点队列已达上限，请等待现有任务完成。"));
    QJsonArray skills;
    for (const auto &skill : task.context.execution.skills)
        skills.append(QJsonObject{{"id", skill.id}, {"version", skill.version}, {"digest", skill.digest}});
    const QJsonObject snapshot{{"memberId", task.context.execution.memberId},
                               {"teamId", task.context.execution.teamId},
                               {"positionId", task.context.execution.positionId},
                               {"gradeId", task.context.execution.gradeProfileId},
                               {"adapter", task.context.execution.model.adapter},
                               {"model", task.context.execution.model.modelId},
                               {"skills", skills}};
    const QJsonObject context{{"taskId", task.taskId},
                              {"assignmentId", task.context.assignment.id},
                              {"endpointId", task.context.endpoint.id},
                              {"projectId", task.projectId},
                              {"workspaceId", task.workspaceId},
                              {"configurationRevision", task.context.execution.profileRevision},
                              {"prompt", task.prompt},
                              {"snapshot", snapshot}};
    // 派发记录不可覆盖，队列清理后仍由日志阻止同 ID 再次执行。
    if (!m_store.create(task.dispatchId, context, error) ||
        !m_store.transition(task.dispatchId, 0, LocalDispatchState::Queued, {}, error))
        return false;
    m_queues[task.context.endpoint.instanceId].enqueue(task);
    m_dispatches.insert(task.dispatchId);
    return true;
}
bool LocalTaskQueue::claim(const QString &instanceId, const Revalidate &revalidate, ClaimedLocalTask *claimed,
                           QString *error) {
    if (error)
        error->clear();
    auto fail = [error](const QString &reason) {
        if (error)
            *error = reason;
        return false;
    };
    if (!claimed || !revalidate)
        return fail(QStringLiteral("领取本地任务必须重新校验当前执行实例、任职和权限。"));
    QMutexLocker lock(&m_mutex);
    auto it = m_queues.find(instanceId);
    if (it == m_queues.end() || it->isEmpty())
        return fail(QStringLiteral("此本地执行节点没有排队任务。"));
    QString waitingReason;
    // 同一任职忙碌时不阻塞其他任职；按原顺序选择第一个仍获授权且有额度的任务。
    for (qsizetype index = 0; index < it->size(); ++index) {
        auto task = it->at(index);
        LocalAssignmentContext fresh;
        QString candidateError;
        // 回调只读当前配置，不执行外部操作，也不能回调本队列。
        if (!revalidate(task, &fresh, &candidateError)) {
            waitingReason = candidateError;
            continue;
        }
        // 领取时采用当前容量及授权；配置变化不得偷偷替换原派发的模型身份。
        if (fresh.endpoint.id != task.context.endpoint.id || fresh.endpoint.instanceId != instanceId ||
            fresh.assignment.id != task.context.assignment.id ||
            fresh.assignment.memberId != task.context.assignment.memberId ||
            fresh.projectId != task.projectId || fresh.workspaceId != task.workspaceId ||
            fresh.capability != task.context.capability || !fresh.access.allowed() ||
            fresh.execution.profileRevision != task.context.execution.profileRevision ||
            fresh.execution.memberId != task.context.execution.memberId ||
            fresh.execution.teamId != task.context.execution.teamId ||
            fresh.execution.positionId != task.context.execution.positionId ||
            fresh.execution.gradeProfileId != task.context.execution.gradeProfileId ||
            !sameExecution(task.context.execution, fresh.execution)) {
            waitingReason = QStringLiteral("排队后任职、配置或项目权限已变化，请取消并重新派发。");
            continue;
        }
        task.context = std::move(fresh);
        EndpointLease lease;
        if (!m_arbiter.acquire(task.context.endpoint, task.context.assignment, task.dispatchId, &lease,
                               &candidateError)) {
            waitingReason = candidateError;
            continue;
        }
        const auto saved = m_store.read(task.dispatchId, error);
        if (saved.isEmpty() ||
            !m_store.transition(task.dispatchId, saved["revision"].toInt(), LocalDispatchState::Starting,
                                {{"dispatchId", task.dispatchId}}, error)) {
            QString releaseError;
            m_arbiter.release(lease, &releaseError);
            return false;
        }
        it->removeAt(index);
        if (it->isEmpty())
            m_queues.erase(it);
        m_active.insert(task.dispatchId, lease);
        *claimed = {task, lease};
        return true;
    }
    return fail(waitingReason.isEmpty() ? QStringLiteral("当前执行节点没有可领取的任职任务。")
                                        : waitingReason);
}
bool LocalTaskQueue::markRunning(const EndpointLease &lease, const QString &runId, QString *error) {
    if (error)
        error->clear();
    QMutexLocker lock(&m_mutex);
    const auto current = m_active.constFind(lease.dispatchId);
    if (current == m_active.cend() || !(current.value() == lease) || runId.isEmpty()) {
        if (error)
            *error = QStringLiteral("运行回执不属于当前派发或缺少运行标识。");
        return false;
    }
    const auto saved = m_store.read(lease.dispatchId, error);
    if (saved.isEmpty())
        return false;
    return m_store.transition(lease.dispatchId, saved["revision"].toInt(), LocalDispatchState::Running,
                              {{"dispatchId", lease.dispatchId}, {"runId", runId}}, error);
}
bool LocalTaskQueue::settle(const EndpointLease &lease, LocalDispatchState outcome, const QString &summary,
                            QString *error) {
    if (error)
        error->clear();
    QMutexLocker lock(&m_mutex);
    const auto it = m_active.constFind(lease.dispatchId);
    if (it == m_active.cend() || !(it.value() == lease)) {
        if (error)
            *error = QStringLiteral("完成通知不属于当前本地派发。");
        return false;
    }
    if (outcome != LocalDispatchState::Complete && outcome != LocalDispatchState::Failed &&
        outcome != LocalDispatchState::Cancelled) {
        if (error)
            *error = QStringLiteral("结果未知时不能释放执行节点占用。");
        return false;
    }
    const auto saved = m_store.read(lease.dispatchId, error);
    if (saved.isEmpty())
        return false;
    auto receipt = saved["receipt"].toObject();
    receipt["dispatchId"] = lease.dispatchId;
    receipt["summary"] = summary;
    if (!m_store.transition(lease.dispatchId, saved["revision"].toInt(), outcome, receipt, error))
        return false;
    if (!m_arbiter.release(lease, error))
        return false;
    m_active.remove(lease.dispatchId);
    m_dispatches.remove(lease.dispatchId);
    return true;
}
bool LocalTaskQueue::cancelPending(const QString &dispatchId, QString *error) {
    if (error)
        error->clear();
    QMutexLocker lock(&m_mutex);
    if (m_active.contains(dispatchId)) {
        if (error)
            *error = QStringLiteral("运行任务需先由执行器确认停止，不能直接释放执行节点。");
        return false;
    }
    for (auto it = m_queues.begin(); it != m_queues.end(); ++it)
        for (qsizetype i = 0; i < it->size(); ++i)
            if (it->at(i).dispatchId == dispatchId) {
                const auto saved = m_store.read(dispatchId, error);
                if (saved.isEmpty() ||
                    !m_store.transition(dispatchId, saved["revision"].toInt(), LocalDispatchState::Cancelled,
                                        {{"dispatchId", dispatchId}}, error))
                    return false;
                it->removeAt(i);
                m_dispatches.remove(dispatchId);
                if (it->isEmpty())
                    m_queues.erase(it);
                return true;
            }
    if (error)
        *error = QStringLiteral("待取消的本地派发不存在。");
    return false;
}
} // namespace exagent::teams
