#include "local_dispatch_store.h"
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonParseError>
#include <QLockFile>
#include <QSaveFile>
#include <QSet>
#include <QUuid>
#include <cmath>
namespace exagent::teams {
namespace {
constexpr qint64 MaxBytes = 131072;
bool integer(const QJsonValue &v, int min, int max) {
    return v.isDouble() && std::isfinite(v.toDouble()) && v.toDouble() >= min && v.toDouble() <= max &&
           std::floor(v.toDouble()) == v.toDouble();
}
bool identifier(const QString &id) {
    return !QUuid(id).isNull() && QUuid(id).toString(QUuid::WithoutBraces) == id;
}
bool snapshotValid(const QJsonObject &snapshot) {
    // 仅持久化执行身份与模型、技能引用，禁止任意字段夹带账号密钥。
    const QStringList fields{"memberId", "teamId", "positionId", "gradeId", "adapter", "model", "skills"};
    if (snapshot.size() != fields.size())
        return false;
    for (const auto &key : fields)
        if (!snapshot.contains(key))
            return false;
    for (const auto &key : {"memberId", "teamId", "positionId", "gradeId"})
        if (!identifier(snapshot[key].toString()))
            return false;
    for (const auto &key : {"adapter", "model"})
        if (!snapshot[key].isString() || snapshot[key].toString().trimmed().isEmpty() ||
            snapshot[key].toString().size() > 256 || snapshot[key].toString().contains(QChar::Null))
            return false;
    if (!snapshot["skills"].isArray() || snapshot["skills"].toArray().size() > 128)
        return false;
    QSet<QString> seen;
    for (const auto &value : snapshot["skills"].toArray()) {
        if (!value.isObject())
            return false;
        const auto skill = value.toObject();
        if (skill.size() != 3)
            return false;
        for (const auto &key : {"id", "version", "digest"})
            if (!skill[key].isString() || skill[key].toString().trimmed().isEmpty() ||
                skill[key].toString().size() > 256 || skill[key].toString().contains(QChar::Null))
                return false;
        const auto id = skill["id"].toString();
        if (seen.contains(id))
            return false;
        seen.insert(id);
    }
    return true;
}
bool contextValid(const QJsonObject &context) {
    const QStringList required{"taskId",      "assignmentId",          "endpointId", "projectId",
                               "workspaceId", "configurationRevision", "prompt",     "snapshot"};
    if (context.size() != required.size())
        return false;
    for (const auto &key : required)
        if (!context.contains(key))
            return false;
    for (const auto &key : {"taskId", "assignmentId", "endpointId"})
        if (!identifier(context[key].toString()))
            return false;
    for (const auto &key : {"projectId", "workspaceId"})
        if (!context[key].isString() || context[key].toString().isEmpty() ||
            context[key].toString().size() > 128)
            return false;
    return integer(context["configurationRevision"], 1, 1000000000) && context["prompt"].isString() &&
           !context["prompt"].toString().trimmed().isEmpty() && context["prompt"].toString().size() <= 8192 &&
           !context["prompt"].toString().contains(QChar::Null) && context["snapshot"].isObject() &&
           snapshotValid(context["snapshot"].toObject());
}
bool receiptValid(const QJsonObject &receipt, const QString &dispatchId) {
    const QStringList fields{"dispatchId", "runId", "summary"};
    if (receipt.isEmpty())
        return true;
    if (receipt["dispatchId"] != dispatchId)
        return false;
    for (auto it = receipt.begin(); it != receipt.end(); ++it)
        if (!fields.contains(it.key()) || !it.value().isString() || it.value().toString().size() > 32768 ||
            it.value().toString().contains(QChar::Null))
            return false;
    return true;
}
bool valid(const QJsonObject &row, const QString &id) {
    // 恢复读取也必须检查运行证据，不能只依赖状态写入入口。
    if ((row["state"] == int(LocalDispatchState::Running) ||
         row["state"] == int(LocalDispatchState::Complete)) &&
        row["receipt"].toObject()["runId"].toString().isEmpty())
        return false;
    return row.size() == 6 && row["version"] == 1 && row["id"] == id &&
           integer(row["revision"], 0, 1000000000) && integer(row["state"], 0, 7) &&
           row["context"].isObject() && contextValid(row["context"].toObject()) &&
           row["receipt"].isObject() && receiptValid(row["receipt"].toObject(), id);
}
bool allowed(int from, int to) {
    switch (LocalDispatchState(from)) {
    case LocalDispatchState::Prepared:
        return to == 1 || to == 6;
    case LocalDispatchState::Queued:
        return to == 2 || to == 6;
    case LocalDispatchState::Starting:
        return to == 3 || to == 5 || to == 7;
    case LocalDispatchState::Running:
        return to == 4 || to == 5 || to == 6 || to == 7;
    case LocalDispatchState::Uncertain:
        return to == 3 || to == 4 || to == 5 || to == 6;
    default:
        return false;
    }
}
bool write(const QString &path, const QJsonObject &row, QString *error) {
    const auto bytes = QJsonDocument(row).toJson(QJsonDocument::Compact);
    if (bytes.size() > MaxBytes || QFileInfo(path).isSymLink()) {
        if (error)
            *error = QStringLiteral("派发日志大小或路径无效。");
        return false;
    }
    QSaveFile file(path);
    file.setDirectWriteFallback(false);
    if (!file.open(QIODevice::WriteOnly) || !file.setPermissions(QFile::ReadOwner | QFile::WriteOwner) ||
        file.write(bytes) != bytes.size() || !file.commit()) {
        if (error)
            *error = QStringLiteral("派发日志保存失败，禁止继续执行。");
        return false;
    }
    return true;
}
} // namespace
LocalDispatchStore::LocalDispatchStore(QString directory) : m_directory(std::move(directory)) {}
QJsonObject LocalDispatchStore::read(const QString &id, QString *error) const {
    if (error)
        error->clear();
    auto fail = [error](const QString &why) {
        if (error)
            *error = why;
        return QJsonObject{};
    };
    if (!identifier(id) || !QDir::isAbsolutePath(m_directory) || QFileInfo(m_directory).isSymLink())
        return fail(QStringLiteral("派发日志标识或目录无效。"));
    const auto path = QDir(m_directory).filePath(id + ".json");
    if (QFileInfo(path).isSymLink())
        return fail(QStringLiteral("派发日志不允许使用符号链接。"));
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return fail(QStringLiteral("派发日志不存在或不可读取。"));
    const auto bytes = file.read(MaxBytes + 1);
    QJsonParseError parse;
    const auto doc = QJsonDocument::fromJson(bytes, &parse);
    if (bytes.size() > MaxBytes || file.error() != QFileDevice::NoError ||
        parse.error != QJsonParseError::NoError || !doc.isObject() || !valid(doc.object(), id))
        return fail(QStringLiteral("派发日志损坏，需人工核对，不自动重新执行。"));
    return doc.object();
}
bool LocalDispatchStore::create(const QString &id, const QJsonObject &context, QString *error) {
    if (error)
        error->clear();
    auto fail = [error](const QString &why) {
        if (error)
            *error = why;
        return false;
    };
    if (!identifier(id) || !contextValid(context) || !QDir::isAbsolutePath(m_directory) ||
        QFileInfo(m_directory).isSymLink() || !QDir().mkpath(m_directory))
        return fail(QStringLiteral("无法准备派发日志目录。"));
    QLockFile lock(QDir(m_directory).filePath(id + ".lock"));
    if (!lock.tryLock(0))
        return fail(QStringLiteral("派发日志正在修改。"));
    const auto path = QDir(m_directory).filePath(id + ".json");
    // 已存在派发不得覆盖；重试必须沿用回执对账或使用新的派发 ID。
    if (QFileInfo::exists(path) || QFileInfo(path).isSymLink())
        return fail(QStringLiteral("派发已存在，禁止覆盖后重新执行。"));
    return write(path,
                 {{"version", 1},
                  {"id", id},
                  {"revision", 0},
                  {"state", 0},
                  {"context", context},
                  {"receipt", QJsonObject{}}},
                 error);
}
bool LocalDispatchStore::transition(const QString &id, int expectedRevision, LocalDispatchState state,
                                    const QJsonObject &receipt, QString *error) {
    if (error)
        error->clear();
    if (!receiptValid(receipt, id) || !identifier(id) || expectedRevision < 0 ||
        expectedRevision >= 1000000000 || !QDir::isAbsolutePath(m_directory) ||
        QFileInfo(m_directory).isSymLink()) {
        if (error)
            *error = QStringLiteral("派发状态更新参数无效。");
        return false;
    }
    QLockFile lock(QDir(m_directory).filePath(id + ".lock"));
    if (!lock.tryLock(0)) {
        if (error)
            *error = QStringLiteral("派发日志正在修改。");
        return false;
    }
    auto row = read(id, error);
    if (row.isEmpty())
        return false;
    if (row["revision"].toInt() != expectedRevision || !allowed(row["state"].toInt(), int(state))) {
        if (error)
            *error = QStringLiteral("派发版本已变化或状态流转非法。");
        return false;
    }
    const auto prior = row["receipt"].toObject()["runId"].toString();
    if ((!prior.isEmpty() && receipt["runId"] != prior) ||
        ((state == LocalDispatchState::Running || state == LocalDispatchState::Complete) &&
         receipt["runId"].toString().isEmpty())) {
        if (error)
            *error = QStringLiteral("派发运行回执缺失或与原运行不一致。");
        return false;
    }
    row["revision"] = expectedRevision + 1;
    row["state"] = int(state);
    row["receipt"] = receipt;
    return write(QDir(m_directory).filePath(id + ".json"), row, error);
}
} // namespace exagent::teams
