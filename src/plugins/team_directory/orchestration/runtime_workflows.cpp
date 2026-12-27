#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/team_runtime.h"
#include "runtime/workflow/graph_execution.h"
#include "runtime/workflow/graph_history.h"
#include "runtime/workflow/plan_contract.h"
#include "workflow_control.h"
#include "plugins/team_directory/orchestration/requirements/requirement_flow.h"
#include <QJsonArray>
#include <QMap>
#include <QSet>
namespace exagent::teams {
using namespace runtime_detail;
using Control = orchestration::WorkflowControl;
bool TeamRuntime::workflowAction(const QString &workflow, int operation) {
    if (operation < 1 || operation > 3) {
        m_error = QStringLiteral("批次操作须为暂停1、恢复2或取消3。");
        emit changed();
        return false;
    }
    const bool ok = commit([&](QJsonObject &root, QString *error) {
        // 图流程的暂停、恢复与取消必须同步令牌和批次控制，旧入口不能单独解除待核对状态。
        if (!find(root, "graphRuns", workflow).isEmpty())
            return applyWorkflowGraphAction(root, workflow, operation, {}, error);
        bool exists = false, unfinished = false;
        for (const auto &v : root["tasks"].toArray()) {
            const auto task = v.toObject();
            if (task["workflow"] == workflow) {
                exists = true;
                unfinished |= !terminal(task["state"].toInt());
            }
        }
        if (!exists) {
            *error = QStringLiteral("执行批次不存在。");
            return false;
        }
        auto controls = root.value("workflowControls").toArray();
        auto saved = find(root, "workflowControls", workflow);
        const int before = saved.isEmpty() ? int(Control::Active) : saved["state"].toInt();
        const int next = operation == 1   ? int(Control::Paused)
                         : operation == 2 ? int(Control::Active)
                                          : int(Control::Cancelled);
        if (before == int(Control::Cancelled) && next != before) {
            *error = QStringLiteral("已取消批次不能恢复或重新派发，请创建新计划。");
            return false;
        }
        if (before == next)
            return true;
        // 规划任务属于另一独立批次，但应随本次返工的源批次一起暂停或停止。
        QSet<QString> linked;
        auto policies = root.value("replanning").toArray();
        for (qsizetype i = 0; i < policies.size(); ++i) {
            auto p = policies[i].toObject();
            const auto rounds = p["rounds"].toArray();
            const auto head =
                rounds.isEmpty() ? p["id"].toString() : rounds.last().toObject()["workflow"].toString();
            bool current = head == workflow;
            for (const auto &v : rounds) {
                const auto r = v.toObject();
                if (r["source"] == workflow && r["state"] == 0) {
                    const auto planning = find(root, "tasks", r["planningTask"].toString());
                    linked.insert(planning["id"].toString());
                    unfinished |= !terminal(planning["state"].toInt());
                    current = true;
                }
            }
            unfinished |= current && p["state"] == 1;
            if (next == int(Control::Cancelled) && current) {
                p["state"] = 0;
                p["detail"] = QStringLiteral("源批次已取消，自动重规划已暂停。");
                policies[i] = p;
            }
        }
        if (!unfinished && operation != 2) {
            *error = QStringLiteral("批次已结束，无需暂停或取消。");
            return false;
        }
        if (saved.isEmpty() && controls.size() >= 256 &&
            orchestration::activeRecordCount(root, "workflowControls", "id") >= 256) {
            *error = QStringLiteral("活动批次控制记录最多256项，请先核对尚未收尾的批次。");
            return false;
        }
        saved = {{"id", workflow}, {"state", next}, {"detail", QString{}}, {"updatedAt", now()}};
        if (!replace(root, "workflowControls", saved)) {
            controls.append(saved);
            root["workflowControls"] = controls;
        }
        if (next == int(Control::Cancelled)) {
            if (root.contains("replanning"))
                root["replanning"] = policies;
            auto tasks = root["tasks"].toArray();
            for (qsizetype i = 0; i < tasks.size(); ++i) {
                auto t = tasks[i].toObject();
                if ((t["workflow"] == workflow || linked.contains(t["id"].toString())) &&
                    (t["state"] == 0 || t["state"] == 1 || t["state"] == 8)) {
                    t["state"] = 6;
                    t["updatedAt"] = now();
                    tasks[i] = t;
                }
            }
            root["tasks"] = tasks;
        }
        return true;
    });
    if (ok && operation == 3)
        stopCancelledWorkflows();
    return ok;
}
void TeamRuntime::stopCancelledWorkflows() {
    // 停止请求不代表执行结束；直到实际对账确认前保留租约和未知状态。
    const orchestration::WorkflowControlIndex controls(m_data);
    for (const auto &v : m_data["tasks"].toArray()) {
        const auto t = v.toObject();
        if ((t["state"] != 2 && t["state"] != 3 && t["state"] != 7) ||
            controls.value(t["workflow"].toString()) != int(Control::Cancelled))
            continue;
        const auto run = t["run"].toString();
        if (run.isEmpty())
            continue;
        const auto binding = find(m_data, "bindings", t["binding"].toString());
        QString error;
        m_host.chat.agent()->remoteAgentAccess(runtime_detail::executionSession(t, binding), 1, {{"run", run}}, &error);
        // 失败不释放任职；详情持久保留，下一次调度继续对账与请求停止。
        auto workflow = t["workflow"].toString();
        if (find(m_data, "workflowControls", workflow).isEmpty())
            for (const auto &p : m_data.value("replanning").toArray())
                for (const auto &v : p.toObject()["rounds"].toArray())
                    if (v.toObject()["planningTask"] == t["id"])
                        workflow = v.toObject()["source"].toString();
        const auto saved = find(m_data, "workflowControls", workflow);
        if (!saved.isEmpty() && saved["detail"].toString() != error.left(1024))
            commit([&](QJsonObject &root, QString *) {
                auto c = find(root, "workflowControls", workflow);
                c["detail"] = error.left(1024);
                c["updatedAt"] = now();
                return replace(root, "workflowControls", c);
            });
    }
}
QVariantMap TeamRuntime::workflowDetails(const QString &workflow) const {
    QVariantMap out;
    for (const auto &v : workflows())
        if (v.toMap()["id"] == workflow)
            out = v.toMap();
    if (out.isEmpty())
        return {};
    QVariantList tasks, related;
    for (const auto &v : m_data["tasks"].toArray())
        if (v.toObject()["workflow"] == workflow) {
            auto t = v.toObject();
            t.remove("prompt");
            t.remove("result");
            t.remove("executionSnapshot");
            t.remove("employeeConfiguration");
            tasks.append(t.toVariantMap());
        }
    for (const auto &p : m_data.value("replanning").toArray()) {
        const auto policy = p.toObject();
        bool owns = policy["id"] == workflow;
        for (const auto &r : policy["rounds"].toArray()) {
            const auto round = r.toObject();
            const auto t = find(m_data, "tasks", round["planningTask"].toString());
            owns |= round["source"] == workflow || round["workflow"] == workflow || t["workflow"] == workflow;
        }
        if (!owns)
            continue;
        QSet<QString> seen;
        const auto append = [&](const QString &id, int relation) {
            if (id == workflow || id.isEmpty() || seen.contains(id))
                return;
            for (const auto &t : m_data["tasks"].toArray())
                if (t.toObject()["workflow"] == id) {
                    related.append(QVariantMap{
                        {"id", id},
                        {"relation", relation},
                        {"title", t.toObject().contains("plan")
                                      ? t.toObject()["plan"].toObject()["goal"].toString().left(120)
                                      : t.toObject()["title"].toString()}});
                    seen.insert(id);
                    break;
                }
        };
        append(policy["id"].toString(), 0);
        for (const auto &r : policy["rounds"].toArray()) {
            const auto round = r.toObject();
            append(round["workflow"].toString(), 1);
            append(find(m_data, "tasks", round["planningTask"].toString())["workflow"].toString(), 2);
        }
    }
    out["tasks"] = tasks;
    out["related"] = related;
    out["detail"] = find(m_data, "workflowControls", workflow)["detail"].toString();
    return out;
}
QVariantList TeamRuntime::workflows() const {
    struct Summary {
        QString title;
        int planned = 0, total = 0, complete = 0, failed = 0, active = 0, pending = 0, uncertain = 0,
            review = 0, rework = 0;
    };
    QSet<QString> requirementWorkflows;
    for(const auto &v:m_data.value("requirementFlows").toArray())
        for(const auto &w:orchestration::requirementFlowWorkflows(v.toObject()))requirementWorkflows.insert(w.toString());
    QSet<QString> sealedWorkflows;
    for(const auto &v:m_data.value("requirementFlows").toArray()) {
        const auto flow=v.toObject();if(flow["state"]!=int(orchestration::RequirementFlowState::Complete))continue;
        for(const auto &p:m_data.value("projectTasks").toArray()) {const auto logical=p.toObject();
            if(logical["requirement"]==flow["requirement"] && logical["requirementVersion"]==flow["revision"])
                for(const auto &w:logical["workflows"].toArray())sealedWorkflows.insert(w.toString());
        }
    }
    QMap<QString, Summary> groups;
    // 先用类型化计数汇总，每个批次最后只创建一次界面映射，避免每项任务复制整张QVariantMap。
    for (const auto &v : m_data["tasks"].toArray()) {
        const auto task = v.toObject();
        auto &g = groups[task["workflow"].toString()];
        if (g.total == 0) {
            g.planned = task.contains("plan") ? 1 : 0;
            g.title = task.contains("plan") ? task["plan"].toObject()["goal"].toString().left(120)
                                            : task["title"].toString();
        }
        ++g.total;
        const int state = task["state"].toInt();
        const bool rejected = state == 4 && task["kind"] == 2 && task["reviewDecision"] == 2;
        QString verdictError;
        const bool verificationFailed=requirementWorkflows.contains(task["workflow"].toString()) && state==4 &&
            (task["plan"].toObject()["key"]=="validation" || task["plan"].toObject()["key"]=="acceptance") &&
            orchestration::requirementVerdict(task["result"].toString(),false,&verdictError)["decision"]!=1;
        if (rejected || verificationFailed || state == 5 || state == 6 || state == 8)
            ++g.failed;
        else if (state == 4)
            ++g.complete;
        else if (state == 7)
            ++g.uncertain;
        else if (state == 0)
            ++g.pending;
        else
            ++g.active;
        if (state == 4 && task["kind"] == 2 && task["reviewDecision"] == 0)
            ++g.review;
        if (rejected)
            ++g.rework;
    }
    const orchestration::WorkflowControlIndex controls(m_data);
    QSet<QString> unresolved;
    for (const auto &v : m_data["graphRuns"].toArray())
        if (v.toObject()["state"] == int(orchestration::GraphRunState::Uncertain))
            unresolved.insert(v.toObject()["id"].toString());
    QVariantList out;
    for (auto it = groups.cbegin(); it != groups.cend(); ++it) {
        const auto &g = it.value();
        auto state = g.uncertain                      ? orchestration::PlanState::Uncertain
                     : g.failed                       ? orchestration::PlanState::Failed
                     : g.review                       ? orchestration::PlanState::Review
                     : g.complete == g.total          ? orchestration::PlanState::Complete
                     : g.active == 0 && g.pending > 0 ? orchestration::PlanState::Decision
                                                      : orchestration::PlanState::Running;
        const auto control = controls.value(it.key());
        // 需求封存限制后续派发，不把已通过的交付任务伪装成暂停或取消。
        const bool delivered=(requirementWorkflows.contains(it.key()) || sealedWorkflows.contains(it.key())) && state==orchestration::PlanState::Complete;
        if (!delivered && control == int(Control::Paused) && g.uncertain == 0)
            state = orchestration::PlanState::Paused;
        if (!delivered && control == int(Control::Cancelled))
            state = g.uncertain ? orchestration::PlanState::Uncertain
                    : g.active  ? orchestration::PlanState::Cancelling
                                : orchestration::PlanState::Cancelled;
        if (unresolved.contains(it.key())) state = orchestration::PlanState::Uncertain;
        out.append(QVariantMap{{"id", it.key()},
                               {"graphRecovery", unresolved.contains(it.key()) ? 1 : 0},
                               {"planned", g.planned},
                               {"title", g.title},
                               {"total", g.total},
                               {"complete", g.complete},
                               {"failed", g.failed},
                               {"active", g.active},
                               {"pending", g.pending},
                               {"uncertain", g.uncertain},
                               {"review", g.review},
                               {"rework", g.rework},
                               {"state", int(state)},
                               {"control", control}, {"manageable", controls.hasWork(it.key())?1:0}});
    }
    return out;
}
} // namespace exagent::teams
