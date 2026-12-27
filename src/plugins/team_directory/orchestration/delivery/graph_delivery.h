#pragma once
#include "runtime/workflow/graph_execution.h"
#include <QJsonObject>
#include <QJsonArray>
#include <QVariantMap>
#include <QHash>

namespace exagent::teams::delivery {
// 同一报告只能选择原批复验或独立补验之一。暂停与未知派发仍占用该报告。
inline bool evidenceBusy(const QJsonObject &root,const QJsonValue &run,const QJsonValue &task) {
    using orchestration::GraphRunState;
    if (run.toString().isEmpty() || task.toString().isEmpty()) return false;
    for (const auto &entry:root["graphRuns"].toArray()) {
        const auto child=entry.toObject();
        const auto source=child["evidenceSource"].toObject();
        if (source["run"]==run && source["task"]==task && child["state"]!=int(GraphRunState::Complete) &&
            child["state"]!=int(GraphRunState::Failed) && child["state"]!=int(GraphRunState::Cancelled)) return true;
    }
    return false;
}

// 多角色复验需逐条保留已验项和原缺项，不能用整轮回执替代。
inline constexpr int graphItemLimit = 64;
bool verifier(const QJsonObject &graph, const QString &id);
QString dispatchedNode(const QJsonObject &run, const QJsonObject &task);
QJsonObject receipt(const QJsonObject &task);
QString version(const QJsonObject &task);
void captureFiles(const QJsonObject &root, QJsonObject &task, const QString &cwd);
bool filesMatch(const QJsonObject &task, const QString &cwd);
bool verifyTree(const QJsonObject &task, const QString &cwd);
QJsonObject focus(const QJsonObject &root, const QJsonObject &run, const QJsonObject &task);
bool sameSource(const QJsonObject &pin, const QJsonObject &task);
QJsonObject assessment(const QJsonObject &root, const QJsonObject &run, const QJsonObject &token);
QVariantMap verdict(const QJsonObject &root, const QJsonObject &run, const QVariantMap &origin);
bool validRecords(const QJsonObject &run);
inline const QString versionIssue = QStringLiteral("原交付版本不可核对，请返回原报告检查版本和授权。");
} // namespace exagent::teams::delivery
