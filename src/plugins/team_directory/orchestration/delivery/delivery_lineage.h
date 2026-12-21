#pragma once
#include "delivery_outcome.h"
#include "graph_delivery.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/projects/project_routes.h"
#include "plugins/team_directory/orchestration/requirements/project_requirement.h"
#include "plugins/team_directory/orchestration/requirements/requirement_flow.h"

namespace exagent::teams::delivery {
// 批次按创建顺序追加，只接受指向更早批次的边。异常来源不回退到当前修订或独立运行。
inline QHash<QString, QVariantMap> origins(const QJsonObject &root, const QString &project,
        QHash<QString,QVariantMap> *outcomes = nullptr, const QJsonObject &target = {}) {
    // 详情仅回溯目标的补证链。列表和派发校验沿用原有全项目索引。
    QSet<QString> chain;
    if (!target.isEmpty()) {
        chain.insert(target["id"].toString());
        auto parent = target["evidenceSource"].toObject()["run"].toString();
        if (!parent.isEmpty()) {
            const auto history = root["graphRuns"].toArray();
            for (qsizetype i = history.size(); i > 0 && !parent.isEmpty(); --i) {
                const auto item = history.at(i-1).toObject();
                if (item["project"] != project || item["id"] != parent) continue;
                chain.insert(parent);
                parent = item["evidenceSource"].toObject()["run"].toString();
            }
        }
    }
    QHash<QString,QJsonObject> tasks, runs;
    QHash<QString,QVariantMap> result;
    for (const auto &v : root["tasks"].toArray()) {
        const auto task = v.toObject();
        if (task["project"] == project && (chain.isEmpty() || chain.contains(task["workflow"].toString())))
            tasks.insert(task["id"].toString(), task);
    }
    const QVariantMap missing{{"sourceIssue",QStringLiteral("需求记录不可用")}};
    for (const auto &v : root["graphRuns"].toArray()) {
        const auto run = v.toObject();
        if (run["project"] != project) continue;
        const auto id = run["id"].toString();
        if (!chain.isEmpty() && !chain.contains(id)) continue;
        const auto graph = run["graph"].toObject();
        // 普通任务也可能从依赖继承 workflow，只有员工节点派发事件和任职快照均吻合才认领。
        QSet<QString> nodes;
        for (const auto &entry : graph["nodes"].toArray()) {
            const auto node = entry.toObject();
            if (node["kind"] == 1) nodes.insert(node["id"].toString());
        }
        QStringList dispatched;
        for (const auto &entry : run["history"].toArray()) {
            const auto event = entry.toObject();
            const auto node = event["node"].toString();
            const auto taskId = event["task"].toString();
            const auto task = tasks.value(taskId);
            if (event["state"] == 1 && nodes.contains(node) && !taskId.isEmpty() &&
                task["workflow"] == id && task["team"] == run["team"] &&
                task["binding"] == run["bindings"].toObject()[node] &&
                task["executionSnapshot"] == run["snapshots"].toObject()[node])
                dispatched.append(taskId);
        }
        QVariantMap info;
        if (run.contains("evidenceSource")) {
            const auto ref = run["evidenceSource"].toObject();
            const auto parent = ref["run"].toString();
            const auto task = tasks.value(ref["task"].toString());
            if (!runs.contains(parent) || runs.value(parent)["team"] != run["team"] ||
                !result.value(parent).value("dispatchedTasks").toStringList().contains(ref["task"].toString()) ||
                task["workflow"] != parent || task["state"] != int(TeamTaskState::Complete) ||
                task["result"].toString().isEmpty() || result.value(parent).contains("sourceIssue") ||
                graph.contains("requirementId") || graph.contains("requirementVersion")) {
                info = missing;
            } else {
                info = result.value(parent);
                info["sourceRun"] = parent;
                info["sourceTask"] = ref["task"].toString();
                info["sourceTitle"] = task["title"].toString();
                info["rootRun"] = info.value("rootRun", parent);
            }
        } else if (graph.contains("requirementId") || graph.contains("requirementVersion")) {
            const auto requirement = graph["requirementId"].toString();
            const int revision = graph["requirementVersion"].toInt();
            const auto demand = runtime_detail::find(root,"requirements",requirement);
            const auto versions = demand["versions"].toArray();
            if (!requirement.isEmpty() && demand["project"] == project && revision > 0 &&
                revision <= versions.size() && versions[revision-1].toObject()["revision"] == revision &&
                id == routes::runKey(project,requirement,revision)) {
                info["requirementId"] = requirement;
                info["requirementVersion"] = revision;
                info["requirementName"] = versions[revision-1].toObject()["name"].toString();
                info["latestRevision"] = int(versions.size());
                // 历史修订和完成验收的需求仍允许阅读，禁止从旧入口新增任务。
                if (revision != versions.size() ||
                    versions.last().toObject()["state"] == int(orchestration::RequirementState::Accepted))
                    info["sourceLock"] = QStringLiteral("需求已验收或版本已变化。");
                for (const auto &value : root["requirementFlows"].toArray()) {
                    const auto flow = value.toObject();
                    if (flow["requirement"] == requirement && flow["revision"] == revision &&
                        flow["state"] == int(orchestration::RequirementFlowState::Complete))
                        info["sourceLock"] = QStringLiteral("此需求版本已完成验收。");
                }
            } else info = missing;
        }
        if (run["deliveryVerdict"].toObject()["outcome"]==int(Outcome::Accepted))
            info["sourceLock"]=QStringLiteral("此需求版本已完成验收。");
        info["dispatchedTasks"] = dispatched;
        if (outcomes && (target.isEmpty() || target["id"] == id))
            outcomes->insert(id,run["deliveryPolicy"]==1 ? verdict(root,run,info) : outcome(run,tasks,info));
        runs.insert(id,run);
        result.insert(id,info);
    }
    return result;
}
}
