#pragma once
#include <QJsonObject>
#include <QStringList>
#include <QSet>
#include <QVariantMap>
namespace exagent::teams::orchestration {
inline const QString fileEvidenceIssue = QStringLiteral("交付文件不可核对或摘要已变化，请复核当前文件并更新验证证据。");
// 图验收覆盖多角色交付。清单采集、回读与复验共用同一上限，单任务验收仍沿用原限制。
inline constexpr int graphFileLimit = 64;
// 取证员工和独立验收人须在提交前获知宿主的实际接收限制。
inline constexpr int browserRecordBytes = 64 * 1024;
inline constexpr int browserRecordSteps = 64;
// 首步由宿主打开页面，剩余额度供同一连续场景使用，不能跨组拼接状态。
inline constexpr int browserActionLimit = browserRecordSteps - 1;
inline QString browserRecordInstructions() {
    return QStringLiteral("浏览器 JSON 最多 %1 字节，steps 须有 1 至 %2 项，action 和 observed 均为非空且不同的字符串。"
                          "超限时由取证人保留原始数据，另存按阶段归纳的实测记录，不得省略失败项。验收人只读核对，超限报缺证。")
        .arg(browserRecordBytes).arg(browserRecordSteps);
}
bool needsEvidence(const QJsonObject &root, const QJsonObject &task);
QString evidenceInstructions(const QJsonObject &root, const QJsonObject &task);
// 两条验收路径共用相同的文件类型限制、无链接读取和摘要校验。
QJsonObject fileManifest(const QString &directory, const QStringList &paths);
// 采集允许保留失败记录供返工，宿主终验必须严格核对完整证据。
enum class ProofUse { General = 0, Capture = 1, HostAcceptance = 2 };
bool browserProofMatches(const QString &directory, const QJsonObject &proof, const QJsonObject &files, const QSet<QString> &entries = {}, ProofUse use = ProofUse::General, QString *failure = nullptr);
QVariantMap planImages(const QString &directory, const QJsonObject &proof, const QJsonObject &plan,
                       const QJsonObject &developer, int group, int step);
bool validSupplementPath(const QString &path);
QString supplementalDigest(const QString &directory, const QString &path, QString *excerpt = nullptr);
// 头行只保留来源和摘要。兼容旧无换行格式时，摘录也必须由相同文件重新生成。
inline QString evidenceNote(const QString &path, const QString &hash, const QString &excerpt, bool legacy = false) {
    auto note=path+" SHA256 "+hash;
    if (!excerpt.isEmpty())
        note+=(legacy?QStringLiteral(" "):QStringLiteral("\n"))+QStringLiteral("记录摘录（最多480字）：")+excerpt;
    return note;
}
bool validEvidence(const QJsonValue &records);
QString verifyDelivery(const QJsonObject &root, QJsonObject &task, const QString &directory, bool capture);
}
