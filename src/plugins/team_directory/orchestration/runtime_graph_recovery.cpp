#include "agent/codex/team_run_guard.h"
#include "plugins/team_directory/execution/parallel_record.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/orchestration/delivery/delivery_lineage.h"
#include "flow_recovery.h"
#include "plugins/network_workers/protocol.h"
#include "workflow_control.h"

namespace exagent::teams {
using namespace runtime_detail;
namespace {
using orchestration::GraphRunState;
using orchestration::GraphTokenState;
using orchestration::WorkflowControl;
enum Decision { Unavailable = 0, RetryTask = 1, ContinueResult = 2, StopBatch = 3 };

// 只核对停在员工节点的派发，不从历史列表、任务名称或相邻批次推断恢复目标。
struct Pending {
    QJsonObject task;
    QString node;
    QJsonArray frontier;
    int remaining = 0;
};
Pending pendingTasks(const QJsonObject &root, const QJsonObject &run, const QString &target) {
    Pending pending;
    QHash<QString, QJsonObject> tasks;
    for (const auto &v : root["tasks"].toArray()) {
        auto task = v.toObject();
        if (task["workflow"] == run["id"])
            tasks.insert(task["id"].toString(), task);
    }
    int priority = 0;
    for (const auto &v : run["tokens"].toArray()) {
        const auto token = v.toObject();
        if (token["state"] != int(GraphTokenState::Task))
            continue;
        const auto task = tasks.value(token["task"].toString());
        const auto state = TeamTaskState(task["state"].toInt());
        pending.frontier.append(QJsonObject{{"id", task["id"]},
                                            {"dispatch", task["dispatch"]},
                                            {"state", task["state"]},
                                            {"run", task["run"]}});
        // 兼容旧版先核对关闭为失败的任务。已完成的并行分支绝不重新入队。
        const int rank = state == TeamTaskState::Uncertain                                     ? 3
                         : state == TeamTaskState::Failed || state == TeamTaskState::Cancelled ? 2
                         : state == TeamTaskState::Complete                                    ? 1
                                                                                               : 0;
        if (rank > 1)
            ++pending.remaining;
        // 从团队任务行进入时精确定位原任务，不能改为处理同批另一个员工。
        if (!target.isEmpty() && task["id"] != target)
            continue;
        if (rank > priority) {
            priority = rank;
            pending.task = task;
            pending.node = token["node"].toString();
        }
    }
    return pending;
}
} // namespace

QVariantMap TeamRuntime::graphRecovery(const QString &id, const QString &task) {
    QString error;
    const auto root = m_store.read(&error);
    if (!error.isEmpty())
        return {{"error", error}};
    return recoveryPreview(root, id, task);
}

QVariantMap TeamRuntime::recoveryPreview(const QJsonObject &root, const QString &id, const QString &target) {
    const auto run = find(root, "graphRuns", id);
    const auto control = find(root, "workflowControls", id);
    if (run["state"] != int(GraphRunState::Uncertain) || control.isEmpty())
        return {{"error", QStringLiteral("当前批次没有待核对的执行。")}};
    const auto pending = pendingTasks(root, run, target);
    const auto task = pending.task;
    if (!target.isEmpty() &&
        (task.isEmpty() || (pending.remaining && task["state"] == int(TeamTaskState::Complete))))
        return {{"error", QStringLiteral("执行状态已变化，请重新核对。")}};
    const auto dispatch = task["dispatch"].toString();
    const auto binding = find(root, "bindings", task["binding"].toString());
    const auto session = executionSession(task, binding);
    const auto agent = m_host.chat.agent();
    bool conflict = false;
    const auto execution = task.isEmpty() ? QString() : agent->teamDispatchRun(session, dispatch, &conflict);
    if (conflict) return {{"error", QStringLiteral("同一派发的运行标识异常，核对原会话前不可恢复。")}};
    const auto report = execution.isEmpty() ? QVariantMap() : agent->networkWorkerReport(session, execution);
    const int receipt = report.value("state").toInt();
    // 原进程退出、等待期限届满或引擎记录变化都要求重新预览，旧页面不能授权新的重试。
    QVariantMap probe;
    const auto reason=codex::guard::blocker(execution.isEmpty()?task["run"].toString():execution,&probe);
    const auto metrics=execution.isEmpty()?QVariantMap():agent->teamRunMetrics(session,{execution}).value(execution);
    // 决策凭据覆盖任务、并行等待项和实时回执。即使批次号相同，迟到回执也使旧确认失效。
    const auto stamp = digest({{"run", run},
                               {"control", control},
                               {"task", task},
                               {"frontier", pending.frontier},
                               {"execution", execution},
                               {"engine",QJsonObject::fromVariantMap(probe)},
                               {"blocked",!reason.isEmpty()},
                               {"receipt", receipt}});
    // remaining 是待核对任务数。检查点余量仅表示可保存的恢复次数，不保证已获准重试。
    const int used=int(task["checkpoints"].toArray().size());
    const int budget=task.isEmpty()?0:qMax(0,orchestration::maxRecoveries-used);
    QVariantMap preview{{"id", id},
                        {"taskState",task["state"].toInt()},
                        {"checkpointCount",used},
                        {"checkpointBudget",budget},
                        {"task", task["id"].toString()},
                        {"title", task["title"].toString()},
                        {"binding", binding["id"].toString()},
                        {"dispatch", dispatch},
                        {"stamp", stamp},
                        {"remaining", pending.remaining},
                        {"mode", int(Unavailable)}};
    if (!probe.isEmpty()) preview["engine"]=probe.value("engine");
    preview["lastProgress"]=metrics.value("last").toLongLong();
    preview["observedTools"]=metrics.value("toolObserved").toInt();
    preview["receipt"]=receipt;
    auto blocked = [&](const QString &reason) {
        preview["reason"] = reason;
        return preview;
    };
    if (task.isEmpty())
        return blocked(QStringLiteral("请等待原执行结束并完成回执核对。"));
    const auto origin = delivery::origins(root, run["project"].toString(), nullptr, run).value(id);
    LocalAssignmentContext ctx;
    QString issue;
    if (origin.contains("sourceLock") || origin.contains("sourceIssue"))
        return blocked(origin.value("sourceLock", origin.value("sourceIssue")).toString());
    if (!origin.value("dispatchedTasks").toStringList().contains(task["id"].toString()) ||
        run["bindings"].toObject()[pending.node] != task["binding"] ||
        run["snapshots"].toObject()[pending.node] != task["executionSnapshot"] ||
        !validateBinding(binding, &ctx, &issue, task["executionSnapshot"].toObject()) ||
        !matchesExecution(task["executionSnapshot"].toObject(),ctx.execution))
        return blocked(QStringLiteral("任职或工作区授权已变化，请先核对绑定。"));
    if (!writable() || orchestration::workflowControl(root, id) != int(WorkflowControl::Paused))
        return blocked(QStringLiteral("当前批次不可恢复，请核对执行权限。"));
    if ((!execution.isEmpty() && !task["run"].toString().isEmpty() && task["run"] != execution) ||
        agent->activeSession(session) || receipt == mesh::Working ||
        m_treeJobs.contains(dispatch + "/collect") || m_treeResults.contains(dispatch + "/collect"))
        return blocked(QStringLiteral("请等待原执行结束并完成回执核对。"));
    const auto tree = task["parallel"].toObject();
    if (task["state"] == int(TeamTaskState::Complete)) {
        // 成功只能来自正常对账及成果汇总，不能由操作人手填或用另一轮回执替代。
        if (task["run"].toString().isEmpty() || (!tree.isEmpty() && tree["state"] != Collected) ||
            (!report.isEmpty() && receipt != mesh::Completed))
            return blocked(QStringLiteral("请等待原执行结束并完成回执核对。"));
        preview["mode"] = int(ContinueResult);
    } else {
        if (receipt == mesh::Completed || (!tree.isEmpty() && tree["state"] != Prepared))
            return blocked(QStringLiteral("已有执行结果，请核对原回执与成果，不能重复派发。"));
        if (!reason.isEmpty()) return blocked(reason);
        if (budget==0)
            return blocked(QStringLiteral("已达恢复上限，请核对执行环境。"));
        preview["mode"] = int(RetryTask);
    }
    return preview;
}

bool TeamRuntime::resolveGraphRecovery(const QString &id, int decision, const QString &stamp,
                                       const QString &target) {
    QString previous;
    const bool ok = commit([&](QJsonObject &root, QString *error) {
        const auto p = recoveryPreview(root, id, target);
        if (stamp.isEmpty() || stamp != p.value("stamp").toString() ||
            (decision != StopBatch && (decision == Unavailable || decision != p.value("mode").toInt()))) {
            *error = QStringLiteral("执行状态已变化，请重新核对。");
            return false;
        }
        // 取消沿用停止协议，仍在运行或结果未知的派发不得提前释放占用。
        if (decision == StopBatch)
            return applyWorkflowGraphAction(root, id, 3, {}, error);
        if (decision == RetryTask) {
            auto task = find(root, "tasks", p.value("task").toString());
            previous = task["dispatch"].toString();
            orchestration::requeue(task, orchestration::RetryOrigin::Manual);
            if (!replace(root, "tasks", task))
                return false;
            // 其余未知分支仍需逐项核对，在最后一个决定前保持整批暂停。
            if (p.value("remaining").toInt() > 1)
                return true;
        }
        auto run = find(root, "graphRuns", id);
        auto control = find(root, "workflowControls", id);
        run["state"] = int(GraphRunState::Running);
        control["state"] = int(WorkflowControl::Active);
        run["detail"] = "";
        control["detail"] = "";
        run["updatedAt"] = now();
        control["updatedAt"] = run["updatedAt"];
        // 原令牌、已完成分支和审批均原位保留，下一轮由正常调度器推进。
        if (!replace(root, "graphRuns", run) || !replace(root, "workflowControls", control) ||
            orchestration::workflowControl(root, id) != int(WorkflowControl::Active)) {
            *error = QStringLiteral("当前批次不可恢复，请核对执行权限。");
            return false;
        }
        return true;
    });
    if (!ok)
        return false;
    if (decision == StopBatch)
        stopCancelledWorkflows();
    if (!previous.isEmpty()) {
        auto lease = m_leases.find(previous);
        if (lease != m_leases.end()) {
            QString error;
            m_arbiter.release(*lease, &error);
            m_leases.erase(lease);
        }
    }
    qInfo().noquote()
        << QStringLiteral("流程核对已保存，批次 %1，决定 %2，原派发 %3").arg(id).arg(decision).arg(previous);
    return true;
}
} // namespace exagent::teams
