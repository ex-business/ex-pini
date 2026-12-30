#pragma once
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSet>

namespace exagent::teams::ledger {
inline constexpr qint64 MaxBytes = 4 * 1024 * 1024;
// 只为新经理批次的运行图和关联任务扩容，旧数据与无关记录仍受原有上限保护。
inline constexpr qint64 StagedBytes = 3 * MaxBytes;
inline bool withinLedgerBudget(const QJsonObject &root,qsizetype size) {
    if (size<=MaxBytes) return true;
    if (size>StagedBytes) return false;
    QSet<QString> staged;
    QJsonArray runs, tasks;
    for (const auto &entry:root["graphRuns"].toArray()) {
        const auto run=entry.toObject();
        if (run["stagePolicy"]==1 && run["managerPolicy"]==1 && run["continuousPolicy"]==1)
            staged.insert(run["id"].toString());
        else runs.append(entry);
    }
    if (staged.isEmpty()) return false;
    for (const auto &entry:root["tasks"].toArray())
        if (!staged.contains(entry.toObject()["workflow"].toString())) tasks.append(entry);
    auto legacy=root;
    legacy["graphRuns"]=runs;
    legacy["tasks"]=tasks;
    return QJsonDocument(legacy).toJson(QJsonDocument::Compact).size()<=MaxBytes;
}
}
