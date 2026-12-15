#pragma once
#include <QJsonObject>
namespace exagent::teams::orchestration {
inline const QString fileEvidenceIssue = QStringLiteral("交付文件不可核对或摘要已变化，请复核当前文件并更新验证证据。");
bool needsEvidence(const QJsonObject &root, const QJsonObject &task);
QString evidenceInstructions(const QJsonObject &root, const QJsonObject &task);
bool validEvidence(const QJsonValue &records);
QString verifyDelivery(const QJsonObject &root, QJsonObject &task, const QString &directory, bool capture);
}
