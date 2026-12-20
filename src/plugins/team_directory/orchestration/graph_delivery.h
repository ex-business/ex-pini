#pragma once
#include <QJsonObject>
#include <QJsonArray>
#include <QVariantMap>
#include <QHash>

namespace exagent::teams::delivery {
// 未设置用途的审批始终是普通放行。显式终审只接受汇合后的验证报告。
enum class ApprovalPurpose : int { General = 0, Acceptance = 1, Automatic = 2 };
// 多角色复验需逐条保留已验项和原缺项，仍受整轮回执长度限制。
inline constexpr int graphItemLimit = 64;
bool finalGate(const QJsonObject &node);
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
