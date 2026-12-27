#pragma once
#include "graph_execution.h"
#include <QSet>

namespace exagent::teams::orchestration {
inline constexpr int ActiveGraphLimit = 64;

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
