#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/orchestration/delivery/graph_delivery.h"
#include "plugins/team_directory/orchestration/delivery/delivery_cycle.h"
#include "plugins/team_directory/projects/project_routes.h"
#include "runtime/workflow/graph_execution.h"
#include "domain/project/project_catalog.h"

namespace exagent::teams {
using namespace runtime_detail;

QVariantMap TeamRuntime::conversationDelivery(const QString &project,
                                             const QString &requirement,
                                             int revision) const {
    // 与启动端共用幂等键，项目、需求版本、图快照三者不一致时不回退到其他批次。
    if (project.isEmpty() || requirement.isEmpty() || revision < 1 ||
        !m_host.chat.projects()->catalog.find(project))
        return {};
    const auto demand = find(m_data, "requirements", requirement);
    if (demand["project"] != project || revision > demand["versions"].toArray().size())
        return {};
    const auto id = routes::runKey(project, requirement, revision);
    const auto run = find(m_data, "graphRuns", id);
    const auto graph = run["graph"].toObject();
    if (run["project"] != project || graph["requirementId"] != requirement ||
        graph["requirementVersion"] != revision)
        return {};

    const auto runs = workflowGraphRuns(project);
    QVariantMap outcome;
    QStringList dispatched;
    for (const auto &value : runs) {
        const auto record = value.toMap();
        if (record.value("id").toString() == id) {
            dispatched = record.value("dispatchedTasks").toStringList();
            for (auto it = record.cbegin(); it != record.cend(); ++it)
                if (it.key().startsWith("delivery") || it.key()=="sourceLock" || it.key()=="latestRevision") outcome.insert(it.key(),it.value());
        }
    }
    const QSet<QString> allowed(dispatched.cbegin(),dispatched.cend());
    auto summary = batchTelemetry({id}, {}, project, &allowed);
    // 仅展示当前需求批次内实际派发的写入，冲突优先于正常汇总。
    QJsonArray trees;
    for (const auto &v : m_data["tasks"].toArray()) {
        const auto t = v.toObject();
        const auto tree = t["parallel"].toObject();
        if (t["workflow"] != id || t["project"] != project || (tree["mode"] != "write" && !tree.contains("retryDispatch")) ||
            !allowed.contains(t["id"].toString())) continue;
        const auto state = tree["state"].toInt();
        trees.append(QJsonObject{{"state",state},{"commit",tree["commit"]},
            {"retry",t["state"]==5 ? tree["retryDispatch"].toString() : QString{}},{"title",t["title"]},
            {"task",t["id"]},
            {"stamp",tree["order"]}});
    }
    const auto proposal=delivery::pendingProposal(run);
    if (!proposal.isEmpty() && allowed.contains(proposal["task"].toString()))
        summary["replanTask"]=proposal["task"];
    summary["trees"] = trees;
    summary["id"] = id;
    for (auto key : {"state", "createdAt", "updatedAt", "detail"})
        summary[key] = run[key];
    // 完成任务仅表示已交付。只有历史中真实通过的人工节点才能显示已批准。
    QSet<QString> approvalNodes;
    for (auto value : graph["nodes"].toArray()) {
        const auto node = value.toObject();
        if (node["kind"] == int(orchestration::GraphNodeKind::Approval) &&
            node["purpose"] != int(delivery::ApprovalPurpose::Automatic))
            approvalNodes.insert(node["id"].toString());
    }
    int approved = 0;
    for (auto value : run["history"].toArray()) {
        const auto event = value.toObject();
        if (approvalNodes.contains(event["node"].toString()) &&
            event["state"] == int(orchestration::GraphRunState::Complete))
            ++approved;
    }
    summary["approvedCount"] = approved;
    QJsonArray gates;
    for (const auto &value : run["tokens"].toArray()) {
        const auto token = value.toObject();
        // 只提供可见任务的定位信息；不向主会话泄露工具输出或用户答复。
        if (run["state"] == 1 && token.contains("wait") && allowed.contains(token["task"].toString())) {
            summary["waitingTask"] = token["task"];
            summary["waitingReason"] = token["wait"];
            if (token["wait"] == int(delivery::WaitReason::Evidence))
                summary["supplement"] = evidenceProgress(run, find(m_data, "tasks", token["task"].toString()));
        }
        if (run["state"] == int(orchestration::GraphRunState::Running) &&
            token["state"] == int(orchestration::GraphTokenState::Approval)) {
            const auto context=token["context"].toArray();
            const auto last=context.isEmpty()?QJsonObject{}:find(m_data,"tasks",context.last().toString());
            gates.append(QJsonObject{{"id", token["id"]},
                {"reportTask",last["id"]},{"reviewer",last["binding"]},
                {"purpose",find(graph,"nodes",token["node"].toString())["purpose"].toInt()},
                {"name", find(graph, "nodes", token["node"].toString())["name"]}});
        }
    }
    // 只有走到指定自动终审节点的事件才显示自动决策，不把一般执行失败误报为拒绝。
    for (auto event : run["history"].toArray()) {
        const auto row=event.toObject();
        if (find(graph,"nodes",row["node"].toString())["purpose"]==int(delivery::ApprovalPurpose::Automatic)
            && (row["state"]==4 || row["state"]==5))
            summary["autoDecision"]=row["state"];
    }
    summary["gates"] = gates;

    // 这里只投影索引，正文、文件、原消息在点击时走原有员工授权检查。
    QHash<QString, QJsonObject> tasks;
    for (auto v : m_data["tasks"].toArray()) {
        const auto t = v.toObject();
        if (t["workflow"] == id && t["project"] == project)
            tasks.insert(t["id"].toString(), t);
    }
    auto rows = summary["tasks"].toArray();
    for (qsizetype i = 0; i < rows.size(); ++i) {
        auto item = rows[i].toObject();
        const auto t = tasks.value(item["id"].toString());
        // 线程图只使用当前项目、本次实际派发的前置任务，禁止把外部依赖带入侧栏。
        QJsonArray dependencies;
        for (const auto &value : t["dependencies"].toArray()) {
            const auto parent = value.toString();
            if (allowed.contains(parent) && tasks.contains(parent))
                dependencies.append(parent);
        }
        item["dependencies"] = dependencies;
        item["report"] = t["state"] == int(TeamTaskState::Complete) && !t["result"].toString().isEmpty() ? 1 : 0;
        item["treeState"] = t["parallel"].toObject()["state"].toInt();
        item["startedAt"] = t["startedAt"];
        item["updatedAt"] = t["updatedAt"];
        item["hasRun"] = t["run"].toString().isEmpty() ? 0 : 1;
        rows[i] = item;
    }
    // 补证独立计费和审批。这里只传最小导航数据，原批次的验收结果不被子批次覆盖。
    // 运行态可能停在人工节点，主会话和流程图共用待审批判定。
    QHash<QString,int> waiting;
    for (const auto &value : m_data.value("graphRuns").toArray()) {
        const auto child = value.toObject();
        if (child["project"] != project || child["state"] != int(orchestration::GraphRunState::Running)) continue;
        for (const auto &token : child["tokens"].toArray())
            if (token.toObject()["state"] == int(orchestration::GraphTokenState::Approval))
                ++waiting[child["id"].toString()];
    }
    QVariantList followups;
    for (const auto &item : runs) {
        const auto child = item.toMap();
        if (child.value("rootRun").toString() != id) continue;
        QVariantMap link;
        for (auto key : {"id","sourceRun","sourceTask","sourceTitle","state","deliveryOutcome"}) link[key] = child.value(key);
        link["approvalCount"] = waiting.value(child.value("id").toString());
        followups.append(link);
    }
    summary["supplements"] = QJsonArray::fromVariantList(followups);
    summary["tasks"] = rows;
    auto result = summary.toVariantMap();
    result.insert(outcome);
    return result;
}
}
