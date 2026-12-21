#pragma once
#include "runtime/workflow/graph_execution.h"
#include <QJsonObject>
#include <QJsonArray>
#include <QVariantMap>
#include <QHash>

namespace exagent::teams::delivery {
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
