#include "workflow_control.h"
#include "execution_overview.h"
#include "runtime/workflow/graph_execution.h"
#include "runtime/workflow/graph_history.h"
#include "plugins/team_directory/orchestration/requirements/requirement_flow.h"
#include "domain/ipc/protocol.h"
#include <QDateTime>
#include <QJsonArray>
#include <QSet>
#include <QUuid>
namespace exagent::teams::orchestration {
bool controlSlotsFull(const QJsonObject &root) {
    // 控制记录只能在首个任务创建后落盘。新流程和独立批次共用额度，按批次去重计入预留。
    const auto controls = root["workflowControls"].toArray();
    const auto runs = root["graphRuns"].toArray();
    if (controls.size() + runs.size() < 256) return false;
    const auto closed = closedGraphIds(root);
    QSet<QString> claimed;
    for (const auto &v : controls) claimed.insert(v.toObject()["id"].toString());
    for (const auto &v : runs) claimed.insert(v.toObject()["id"].toString());
    return claimed.subtract(closed).size() >= 256;
}

bool validWorkflowControls(const QJsonObject &root) {
    if (!root.contains("workflowControls"))
        return true;
    if (!root["workflowControls"].isArray() || (root["workflowControls"].toArray().size() > 256 &&
        activeRecordCount(root, "workflowControls", "id") > 256))
        return false;
    QSet<QString> workflows, seen;
    for (const auto &v : root["tasks"].toArray())
        workflows.insert(v.toObject()["workflow"].toString());
    for (const auto &v : root["workflowControls"].toArray()) {
        const auto c = v.toObject();
        const auto id = c["id"].toString();
        if (!v.isObject() || c.size() != 4 || !c["id"].isString() ||
            QUuid(id).toString(QUuid::WithoutBraces) != id || QUuid(id).isNull() || !workflows.contains(id) ||
            seen.contains(id) || !ipc::integer(c["state"], 0, 2) || !c["detail"].isString() ||
            c["detail"].toString().size() > 1024 || c["detail"].toString().contains(QChar::Null) ||
            !c["updatedAt"].isString() ||
            !QDateTime::fromString(c["updatedAt"].toString(), Qt::ISODateWithMs).isValid())
            return false;
        seen.insert(id);
    }
    return true;
}
WorkflowControlIndex::WorkflowControlIndex(const QJsonObject &root) {
    for (const auto &v : root["workflowControls"].toArray()) {
        const auto c = v.toObject();
        m_states.insert(c["id"].toString(), c["state"].toInt());
    }
    // 兼容旧版仅从批次入口解除暂停的记录，未知状态仍然阻止新派发。
    for (const auto &v : root["graphRuns"].toArray()) {
        const auto graph = v.toObject();
        if (graph["state"] == int(GraphRunState::Uncertain)) {
            const auto id = graph["id"].toString();
            m_states[id] = qMax(m_states.value(id), int(WorkflowControl::Paused));
        }
    }
    const auto requirementStates=requirementWorkflowStates(root);
    for(auto it=requirementStates.begin();it!=requirementStates.end();++it)
        m_states[it.key()]=qMax(m_states.value(it.key(),0),it.value());
    // 已验收需求版本的全部关联批次封存，旧草稿也不能通过单项入口重新排队。
    for(const auto &f:root["requirementFlows"].toArray())if(f.toObject()["state"]==int(RequirementFlowState::Complete))
        for(const auto &p:root["projectTasks"].toArray()) {
            const auto flow=f.toObject(),logical=p.toObject();
            if(flow["requirement"]==logical["requirement"] && flow["revision"]==logical["requirementVersion"])
                for(const auto &w:logical["workflows"].toArray())m_states[w.toString()]=2;
        }
    // 同一批次被两套流程同时认领时阻止新派发，取消仍优先，原运行继续对账。
    for (const auto &id : conflictingWorkflows(root))
        m_states[id] = qMax(m_states.value(id), int(WorkflowControl::Paused));
    const auto direct = m_states;
    QHash<QString, QString> planning;
    for (const auto &v : root["tasks"].toArray()) {
        const auto t = v.toObject();
        if (t["state"] != 4 && t["state"] != 5 && t["state"] != 6)
            m_unfinished.insert(t["workflow"].toString());
        if (t["purpose"] == 1)
            planning.insert(t["id"].toString(), t["workflow"].toString());
    }
    // 每次调度/投影仅建立一次索引，不按任务和轮次反复全表扫描。
    for (const auto &p : root["replanning"].toArray()) {
        const auto policy = p.toObject();
        const auto rounds = policy["rounds"].toArray();
        if (policy["state"] == 1)
            m_unfinished.insert(
                rounds.isEmpty()
                    ? policy["id"].toString()
                    : rounds.last()
                          .toObject()[rounds.last().toObject()["state"] == 0 ? "source" : "workflow"]
                          .toString());
        for (const auto &v : rounds) {
            const auto r = v.toObject();
            const auto workflow = planning.value(r["planningTask"].toString());
            if (!workflow.isEmpty()) {
                m_states[workflow] =
                    qMax(m_states.value(workflow, 0), direct.value(r["source"].toString(), 0));
                if (r["state"] == 0 && m_unfinished.contains(workflow))
                    m_unfinished.insert(r["source"].toString());
            }
        }
    }
}
int workflowControl(const QJsonObject &root, const QString &workflow) {
    return WorkflowControlIndex(root).value(workflow);
}
} // namespace exagent::teams::orchestration
