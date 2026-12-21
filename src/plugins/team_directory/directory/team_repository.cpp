#include "team_repository.h"
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonParseError>
#include <QLockFile>
#include <QSaveFile>
#include <QSet>
#include <cmath>
#include <limits>
namespace exagent::teams {
namespace {
constexpr qint64 MaxBytes = 1024 * 1024;
const QStringList Collections{"teams",    "positions", "grades",    "members",
                              "bindings", "grants",    "endpoints", "assignments"};
bool integer(const QJsonValue &v, int minimum, int maximum) {
    return v.isDouble() && std::isfinite(v.toDouble()) && v.toDouble() >= minimum &&
           v.toDouble() <= maximum && std::floor(v.toDouble()) == v.toDouble();
}
bool valid(const QJsonObject &data) {
    if (data.size() != Collections.size() + 2 || data["version"] != 2 ||
        !integer(data["revision"], 0, 1000000000))
        return false;
    // 仓储只验证封装和 ID 唯一性；业务引用与授权须由领域服务验证后才能发布。
    for (const auto &name : Collections) {
        if (!data[name].isArray() || data[name].toArray().size() > 2048)
            return false;
        QSet<QString> ids;
        for (const auto &value : data[name].toArray()) {
            if (!value.isObject())
                return false;
            const auto id = value.toObject()["id"].toString();
            if (id.isEmpty() || id.size() > 128 || ids.contains(id))
                return false;
            ids.insert(id);
        }
    }
    return true;
}
} // namespace
LocalTeamRepository::LocalTeamRepository(QString directory) : m_directory(std::move(directory)) {}
QJsonObject LocalTeamRepository::empty() {
    QJsonObject data{{"version", 2}, {"revision", 0}};
    for (const auto &name : Collections)
        data[name] = QJsonArray{};
    return data;
}
QJsonObject LocalTeamRepository::read(QString *error) const {
    if (error)
        error->clear();
    auto fail = [error](const QString &reason) {
        if (error)
            *error = reason;
        return QJsonObject{};
    };
    if (m_directory.isEmpty() || !QDir::isAbsolutePath(m_directory) || QFileInfo(m_directory).isSymLink())
        return fail(QStringLiteral("团队存储目录无效。"));
    const auto path = QDir(m_directory).filePath("teams.json");
    if (QFileInfo(path).isSymLink())
        return fail(QStringLiteral("团队配置不允许使用符号链接。"));
    if (!QFileInfo::exists(path))
        return empty();
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return fail(QStringLiteral("无法读取团队配置：%1").arg(file.errorString()));
    const auto bytes = file.read(MaxBytes + 1);
    if (bytes.size() > MaxBytes || file.error() != QFileDevice::NoError)
        return fail(QStringLiteral("团队配置过大或读取失败。"));
    QJsonParseError parse;
    const auto document = QJsonDocument::fromJson(bytes, &parse);
    auto data = document.object();
    // 兼容首版六类配置，读取升级不改写原文件，下一次显式保存才发布新格式。
    if (data["version"] == 1 && data.size() == 8) {
        data["version"] = 2;
        data["endpoints"] = QJsonArray{};
        data["assignments"] = QJsonArray{};
    }
    if (parse.error != QJsonParseError::NoError || !document.isObject() || !valid(data))
        return fail(QStringLiteral("团队配置损坏或版本不受支持，原文件保持不变。"));
    return data;
}
bool LocalTeamRepository::save(const QJsonObject &data, int expectedRevision, QString *error) {
    if (error)
        error->clear();
    auto fail = [error](const QString &reason) {
        if (error)
            *error = reason;
        return false;
    };
    if (expectedRevision < 0 || expectedRevision >= 1000000000 || !valid(data) ||
        data["revision"].toInt() != expectedRevision + 1)
        return fail(QStringLiteral("团队配置或保存版本无效。"));
    const auto bytes = QJsonDocument(data).toJson(QJsonDocument::Compact);
    if (bytes.size() > MaxBytes)
        return fail(QStringLiteral("团队配置超过大小上限。"));
    if (!QDir::isAbsolutePath(m_directory) || QFileInfo(m_directory).isSymLink() ||
        !QDir().mkpath(m_directory))
        return fail(QStringLiteral("无法准备团队存储目录。"));
    QLockFile lock(QDir(m_directory).filePath("teams.lock"));
    if (!lock.tryLock(0))
        return fail(QStringLiteral("团队配置正在被其他进程修改。"));
    QString readError;
    const auto current = read(&readError);
    if (!readError.isEmpty())
        return fail(readError);
    if (current["revision"].toInt(-1) != expectedRevision)
        return fail(QStringLiteral("团队配置已更新，请重新加载后保存。"));
    // 禁止非原子回退，避免失败时破坏原文件；新配置不包含凭据正文。
    QSaveFile file(QDir(m_directory).filePath("teams.json"));
    file.setDirectWriteFallback(false);
    if (!file.open(QIODevice::WriteOnly) || !file.setPermissions(QFile::ReadOwner | QFile::WriteOwner) ||
        file.write(bytes) != bytes.size() || !file.commit())
        return fail(QStringLiteral("团队配置保存失败，原版本保持不变。"));
    return true;
}
} // namespace exagent::teams
