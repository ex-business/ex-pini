#pragma once
#include <QJsonObject>
#include <QStringList>
namespace exagent::teams::orchestration {
inline const QString fileEvidenceIssue = QStringLiteral("交付文件不可核对或摘要已变化，请复核当前文件并更新验证证据。");
bool needsEvidence(const QJsonObject &root, const QJsonObject &task);
QString evidenceInstructions(const QJsonObject &root, const QJsonObject &task);
// 两条验收路径共用相同的文件类型限制、无链接读取和摘要校验。
QJsonObject fileManifest(const QString &directory, const QStringList &paths);
bool validEvidence(const QJsonValue &records);
QString verifyDelivery(const QJsonObject &root, QJsonObject &task, const QString &directory, bool capture);
}
