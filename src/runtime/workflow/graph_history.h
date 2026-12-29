#pragma once
#include "graph_execution.h"
#include <QSet>

namespace exagent::teams::orchestration {
inline constexpr int ActiveGraphLimit = 64;
inline constexpr int SignWaitLimit = 16;
inline constexpr int StoredGraphLimit = ActiveGraphLimit + SignWaitLimit;

// 等签收不消耗派发名额。恢复、拒绝及审批落盘仍需保留账本空间，不能以统计结果当作授权。
inline qsizetype awaitingSignatures(const QJsonObject &root) {
    QSet<QString> waiting;
    for (const auto &v:root["graphRuns"].toArray()) {
        const auto run=v.toObject();
        if (!run.contains("phases") || run["state"]!=int(GraphRunState::Running)) continue;
        bool approval=false,other=false;
        for (const auto &item:run["tokens"].toArray()) {
            const auto t=item.toObject();
            if (t["state"]==int(GraphTokenState::Approval) && t["node"]=="delivery-7") approval=true;
            else if (t["state"]!=int(GraphTokenState::Complete)) other=true;
        }
        if (approval && !other) waiting.insert(run["id"].toString());
    }
    if (waiting.isEmpty()) return 0;
    for (const auto &v:root["tasks"].toArray()) {
        const auto t=v.toObject();
        if (t["state"]!=4 && t["state"]!=5 && t["state"]!=6) waiting.remove(t["workflow"].toString());
    }
    for (const auto &v:root["participations"].toArray()) {
        const auto request=v.toObject();
        if (request["state"].toInt()<3) waiting.remove(request["flow"].toString());
    }
    return qMin<qsizetype>(SignWaitLimit,waiting.size());
}

// 只把完整收尾的批次移出活动额度。取消可能早于子进程退出，不能按流程终态单独判定。
inline QSet<QString> closedGraphIds(const QJsonObject &root) {
    QSet<QString> ids;
    for (const auto &value : root["graphRuns"].toArray()) {
        const auto run = value.toObject();
        const auto state = GraphRunState(run["state"].toInt());
        if (state == GraphRunState::Complete || state == GraphRunState::Failed || state == GraphRunState::Cancelled)
            ids.insert(run["id"].toString());
    }
    // TeamTaskState 的完成、失败、已取消才可归档。待核对、受阻、仍需人工处理的一律留在活动区。
    for (const auto &value : root["tasks"].toArray()) {
        const auto task = value.toObject();
        if (task["state"] != 4 && task["state"] != 5 && task["state"] != 6)
            ids.remove(task["workflow"].toString());
    }
    for (const auto &value : root["participations"].toArray()) {
        const auto request = value.toObject();
        if (request["state"].toInt() < 3)
            ids.remove(request["flow"].toString());
    }
    return ids;
}

inline qsizetype activeGraphCount(const QJsonObject &root) {
    const auto count = root["graphRuns"].toArray().size();
    return count < ActiveGraphLimit ? count : count - closedGraphIds(root).size();
}

// 任务、控制记录共用同一批次口径，独立任务和其他流程的上限保持不变。
inline qsizetype activeRecordCount(const QJsonObject &root, const QString &array, const QString &owner) {
    const auto closed = closedGraphIds(root);
    qsizetype count = 0;
    for (const auto &value : root[array].toArray())
        if (!closed.contains(value.toObject()[owner].toString())) ++count;
    return count;
}
} // namespace exagent::teams::orchestration
