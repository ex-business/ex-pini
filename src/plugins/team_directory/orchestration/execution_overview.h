#pragma once
#include <QJsonObject>
#include <QSet>
#include <QVariantMap>

namespace exagent::teams::orchestration {
// 归属按原批次引用确定。同一需求可在独立目录执行多批，不能以需求名合并。
enum class ExecutionOwner : int { Unknown = 0, Requirement = 1, Graph = 2 };
QSet<QString> conflictingWorkflows(const QJsonObject &root);
QJsonObject executionOverview(const QJsonObject &root, ExecutionOwner owner, const QJsonObject &source,
                              const QSet<QString> &approvals, const QVariantMap &outcome = {},
                              const QVariantMap &origin = {});
}
