#pragma once
#include "plugins/team_directory/directory/assignment_resolver.h"
#include "local_dispatch_store.h"
#include <QQueue>
#include <QSet>
#include <functional>
namespace exagent::teams {
struct QueuedLocalTask {
    QString taskId, dispatchId, projectId, workspaceId, prompt;
    LocalAssignmentContext context;
};
struct ClaimedLocalTask {
    QueuedLocalTask task;
    EndpointLease lease;
};
// 队列只做输入仲裁，队列持久记录派发，调用方负责执行器适配，不自动注入 Shell。
class LocalTaskQueue {
  public:
    explicit LocalTaskQueue(LocalDispatchStore &store) : m_store(store) {}
    using Revalidate = std::function<bool(const QueuedLocalTask &, LocalAssignmentContext *, QString *)>;
    bool enqueue(const QueuedLocalTask &, QString *error);
    bool claim(const QString &instanceId, const Revalidate &, ClaimedLocalTask *, QString *error);
    bool markRunning(const EndpointLease &, const QString &runId, QString *error);
    bool settle(const EndpointLease &, LocalDispatchState outcome, const QString &summary, QString *error);
    bool cancelPending(const QString &dispatchId, QString *error);

  private:
    LocalDispatchStore &m_store;
    QMutex m_mutex;
    QHash<QString, QQueue<QueuedLocalTask>> m_queues;
    QSet<QString> m_dispatches;
    QHash<QString, EndpointLease> m_active;
    LocalEndpointArbiter m_arbiter;
};
} // namespace exagent::teams
