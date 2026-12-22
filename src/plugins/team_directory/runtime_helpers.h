#pragma once
#include "team_runtime.h"
#include <QCryptographicHash>
#include <QDateTime>
#include <QJsonArray>
#include <QJsonDocument>
#include <QStandardPaths>
#include <QUuid>
namespace exagent::teams::runtime_detail {
// 旧版核对关闭没有单独状态，只有此前缀与派发回执同时吻合时才补做对账。
inline QString closedDispatchPrefix() {
    return QStringLiteral("用户已核对并关闭不确定派发；未自动重放。\n");
}
// 执行、停止、对账和成果跳转必须指向同一会话。旧记录继续使用原任职会话。
inline QString executionSession(const QJsonObject &task, const QJsonObject &binding) {
    return task.value("acceptanceSession").toString(binding.value("session").toString());
}
inline QJsonObject freezeExecution(const ExecutionSnapshot &s) {
    QJsonArray skills;
    for(const auto &ref:s.skills)skills.append(QJsonObject{{"id",ref.id},{"version",ref.version},{"digest",ref.digest}});
    return {{"member",s.memberId},{"team",s.teamId},{"position",s.positionId},{"grade",s.gradeProfileId},
        {"adapter",s.model.adapter},{"model",s.model.modelId},{"revision",s.profileRevision},{"skills",skills}};
}
// 旧任务仍严格比较整个执行快照。新批次额外字段由绑定校验和批次账本分别校验。
inline bool matchesExecution(QJsonObject snapshot, const ExecutionSnapshot &execution) {
    snapshot.remove("batch");
    return snapshot == freezeExecution(execution);
}
inline QString rootPath() {
    return QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) + "/micro-teams/runtime";
}
inline QString uuid() {
    return QUuid::createUuid().toString(QUuid::WithoutBraces);
}
inline QString now() {
    return QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
}
inline QJsonObject find(const QJsonObject &root, const QString &collection, const QString &id) {
    for (const auto &v : root[collection].toArray())
        if (v.toObject()["id"] == id)
            return v.toObject();
    return {};
}
inline bool replace(QJsonObject &root, const QString &collection, const QJsonObject &row) {
    auto rows = root[collection].toArray();
    for (qsizetype i = 0; i < rows.size(); ++i)
        if (rows[i].toObject()["id"] == row["id"]) {
            rows[i] = row;
            root[collection] = rows;
            return true;
        }
    return false;
}
inline bool text(const QJsonValue &v, int maximum) {
    return v.isString() && !v.toString().trimmed().isEmpty() && v.toString().size() <= maximum &&
           !v.toString().contains(QChar::Null);
}
inline bool terminal(int state) {
    return state == 4 || state == 5 || state == 6;
}
inline QString digest(const QJsonObject &row) {
    return QString::fromLatin1(QCryptographicHash::hash(QJsonDocument(row).toJson(QJsonDocument::Compact),
                                                        QCryptographicHash::Sha256)
                                   .toHex());
}
inline QString identityDigest(const ExecutionSnapshot &s) {
    return digest({{"member", s.memberId},
                   {"team", s.teamId},
                   {"position", s.positionId},
                   {"grade", s.gradeProfileId}});
}
} // namespace exagent::teams::runtime_detail
