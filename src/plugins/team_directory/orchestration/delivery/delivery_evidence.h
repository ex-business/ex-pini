#pragma once
#include <QJsonObject>
#include <QStringList>
#include <QSet>
namespace exagent::teams::orchestration {
inline const QString fileEvidenceIssue = QStringLiteral("交付文件不可核对或摘要已变化，请复核当前文件并更新验证证据。");
// 图验收覆盖多角色交付。清单采集、回读与复验共用同一上限，单任务验收仍沿用原限制。
inline constexpr int graphFileLimit = 64;
bool needsEvidence(const QJsonObject &root, const QJsonObject &task);
QString evidenceInstructions(const QJsonObject &root, const QJsonObject &task);
// 两条验收路径共用相同的文件类型限制、无链接读取和摘要校验。
QJsonObject fileManifest(const QString &directory, const QStringList &paths);
bool browserProofMatches(const QString &directory, const QJsonObject &proof, const QJsonObject &files, const QSet<QString> &entries = {});
bool validSupplementPath(const QString &path);
QString supplementalDigest(const QString &directory, const QString &path, QString *excerpt = nullptr);
bool validEvidence(const QJsonValue &records);
QString verifyDelivery(const QJsonObject &root, QJsonObject &task, const QString &directory, bool capture);
}
