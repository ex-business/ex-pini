#pragma once
#include "plugins/team_directory/runtime_helpers.h"
#include "requirements/requirement_flow.h"
#include <QDir>
#include <QFileInfo>
#include <QSaveFile>

namespace exagent::teams::orchestration::lead {
// 每个来源单独保存最近的建议，不保存模型正文、命令、凭据或交付内容。历史永远不作为执行授权。
inline QString historyPath(const QJsonObject &view) {
    const auto key = runtime_detail::digest({{"source",view["source"]},{"project",view["project"]},
                                            {"owner",view["owner"]},{"revision",view["revision"]}});
    return QDir(runtime_detail::rootPath()).filePath("lead-" + key + ".json");
}
inline constexpr int historyLimit = 100;
inline bool history(const QJsonObject &view, QJsonArray &rows) {
    const auto path = historyPath(view);
    const QFileInfo info(path);
    if (info.isSymLink()) return false;
    if (!info.exists()) return true;
    QFile file(path);
    if (!info.isFile() || !file.open(QIODevice::ReadOnly)) return false;
    const auto bytes = file.read(256*1024+1);
    if (file.error()!=QFile::NoError || bytes.size()>256*1024) return false;
    const auto doc = QJsonDocument::fromJson(bytes);
    if (!doc.isArray() || doc.array().size()>historyLimit) return false;
    for (const auto &entry : doc.array()) {
        const auto item = entry.toObject();
        if (item["source"]!=view["source"] || item["project"]!=view["project"] ||
            item["owner"]!=view["owner"] || item["action"].toInt()<1 || item["action"].toInt()>6 ||
            item["reason"].toString().size()>256 || item["key"].toString().size()!=64) return false;
    }
    rows = doc.array();
    return true;
}
inline bool record(const QJsonObject &view, int revision) {
    if (view.isEmpty() || view["owner"].toInt() == 0) return true;
    const auto advice = view["recommendation"].toObject();
    QJsonArray rows;
    if (!history(view,rows)) return false;
    const auto key = advice["key"].toString();
    if (key.isEmpty() || (!rows.isEmpty() && rows.last().toObject()["key"]==key)) return true;
    QJsonObject entry{{"at",runtime_detail::now()},{"ledgerRevision",revision}};
    for (const auto field : {"project","source","owner","completedTasks","runningTasks","queuedTasks"})
        entry[field] = view[field];
    for (const auto field : {"key","progress","action","actor","reason","until"})
        entry[field] = advice[field];
    rows.append(entry);
    while (rows.size()>historyLimit) rows.removeFirst();
    const auto bytes = QJsonDocument(rows).toJson(QJsonDocument::Compact);
    QSaveFile file(historyPath(view));
    file.setDirectWriteFallback(false);
    return bytes.size()<=256*1024 && file.open(QIODevice::WriteOnly) &&
        file.setPermissions(QFile::ReadOwner|QFile::WriteOwner) && file.write(bytes)==bytes.size() && file.commit();
}

// 仅响应已落盘的流程或任务变化。刷新视图、重启读取及同一事件重放都不创建新建议。
inline void changed(const TeamRuntime &runtime, const QJsonObject &before, const QJsonObject &after) {
    if (before["revision"] == after["revision"] || after.isEmpty()) return;
    QSet<QString> affected;
    const auto oldTasks = before["tasks"].toArray();
    const auto tasks = after["tasks"].toArray();
    for (qsizetype i=0; i<tasks.size(); ++i)
        if (i>=oldTasks.size() || oldTasks.at(i)!=tasks.at(i))
            affected.insert(tasks.at(i).toObject()["workflow"].toString());
    for (bool graph : {true,false}) {
        const auto name = graph ? "graphRuns" : "requirementFlows";
        const auto old = before[name].toArray();
        const auto sources = after[name].toArray();
        for (qsizetype i=0; i<sources.size(); ++i) {
            const auto source = sources.at(i).toObject();
            const auto id = source["id"].toString();
            if (i<old.size() && old.at(i)==source) {
                bool relevant = graph && affected.contains(id);
                if (!graph && !affected.isEmpty())
                    for (const auto &wf : requirementFlowWorkflows(source)) relevant |= affected.contains(wf.toString());
                if (!relevant) continue;
            }
            const auto detail = graph ? runtime.workflowGraphRunDetails(id) : runtime.requirementFlowDetails(id);
            const auto view = QJsonObject::fromVariantMap(detail.value("executionOverview").toMap());
            if (!record(view, after["revision"].toInt()))
                qWarning() << "项目负责人建议未能保存，原派发保持不变，流程" << id;
        }
    }
}
}
