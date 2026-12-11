#include "employee_configuration_store.h"
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QLockFile>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QUuid>

namespace exagent::teams {
namespace {
constexpr qint64 MaxBytes = 512 * 1024;
bool identifier(const QString &value) {
    const QUuid id(value);
    return !id.isNull() && id.toString(QUuid::WithoutBraces) == value;
}
bool text(const QJsonValue &value, int maximum) {
    return value.isString() && !value.toString().trimmed().isEmpty()
        && value.toString().size() <= maximum && !value.toString().contains(QChar::Null);
}
bool integer(const QJsonValue &value, int minimum, int maximum) {
    return value.isDouble() && value.toDouble() == value.toInt(-1)
        && value.toInt() >= minimum && value.toInt() <= maximum;
}
}
EmployeeConfigurationStore::EmployeeConfigurationStore(QString directory) : m_directory(std::move(directory)) {}

bool EmployeeConfigurationStore::safe(const QString &member) const {
    if (!identifier(member) || !QDir::isAbsolutePath(m_directory)) return false;
    // 拒绝任何祖先链接，防止独立配置文件经重定向写到其他用户数据目录。
    auto path = QDir::cleanPath(m_directory);
    while (path != QDir::rootPath()) {
        if (QFileInfo(path).isSymLink()) return false;
        path = QFileInfo(path).absolutePath();
    }
    return !QFileInfo(QDir(m_directory).filePath(member + ".json")).isSymLink()
        && !QFileInfo(QDir(m_directory).filePath(member + ".lock")).isSymLink();
}

bool EmployeeConfigurationStore::valid(const QJsonObject &record) {
    // 限制实际序列化体积，覆盖 JSON 转义与来源元数据，给目录、用户输入保留预算。
    if (QJsonDocument(record).toJson(QJsonDocument::Compact).size() > 24000) return false;
    if (record.size() != 5 || record["schema"] != 1 || !identifier(record["member"].toString())
        || !integer(record["revision"], 0, 1000000000) || !record["skills"].isArray()
        || record["skills"].toArray().size() > 32 || !record["memories"].isArray()
        || record["memories"].toArray().size() > 128) return false;
    static const QRegularExpression hash("^[a-f0-9]{64}$");
    QSet<QString> skills, memories;
    for (const auto &value : record["skills"].toArray()) {
        const auto skill = value.toObject();
        if (skill.size() != 3 || !text(skill["id"],256) || !text(skill["version"],256)
            || !skill["digest"].isString() || !hash.match(skill["digest"].toString()).hasMatch()
            || skills.contains(skill["id"].toString())) return false;
        skills.insert(skill["id"].toString());
    }
    qsizetype memoryCharacters = 0;
    for (const auto &value : record["memories"].toArray()) {
        const auto memory = value.toObject();
        if (memory.size() != 8 || !identifier(memory["id"].toString())
            || memories.contains(memory["id"].toString()) || !integer(memory["scope"],1,3)
            || !identifier(memory["owner"].toString()) || !text(memory["text"],2000)
            || !text(memory["session"],120) || !text(memory["message"],120)
            || !memory["source"].isString() || !hash.match(memory["source"].toString()).hasMatch()
            || !memory["updatedAt"].isString()
            || !QDateTime::fromString(memory["updatedAt"].toString(),Qt::ISODateWithMs).isValid()) return false;
        if (memory["scope"] == int(EmployeeMemoryScope::Employee) && memory["owner"] != record["member"]) return false;
        memories.insert(memory["id"].toString());
        // 为下一轮沟通和任务保留输入预算，不能保存一个无法再通过会话修复的配置。
        memoryCharacters += memory["text"].toString().size();
        if (memoryCharacters > 16000) return false;
    }
    return true;
}

QJsonObject EmployeeConfigurationStore::read(const QString &member, QString *error) const {
    error->clear();
    if (!safe(member)) { *error=QStringLiteral("员工配置存储路径无效。"); return {}; }
    QFile file(QDir(m_directory).filePath(member + ".json"));
    if (!file.exists()) return {{"schema",1},{"revision",0},{"member",member},{"skills",QJsonArray{}},{"memories",QJsonArray{}}};
    if (!file.open(QIODevice::ReadOnly)) { *error=QStringLiteral("员工配置不可读取。"); return {}; }
    const auto bytes=file.read(MaxBytes+1);
    QJsonParseError parse;
    const auto document=QJsonDocument::fromJson(bytes,&parse);
    if (bytes.size()>MaxBytes || file.error()!=QFileDevice::NoError || parse.error!=QJsonParseError::NoError
        || !document.isObject() || !valid(document.object()) || document.object()["member"] != member) {
        *error=QStringLiteral("员工配置损坏，已保留原文件。"); return {};
    }
    return document.object();
}

bool EmployeeConfigurationStore::save(const QString &member, int revision, const QJsonObject &next, QString *error) const {
    error->clear();
    const auto bytes=QJsonDocument(next).toJson(QJsonDocument::Compact);
    if (!safe(member) || !valid(next) || next["member"] != member || revision < 0 || revision >= 1000000000
        || next["revision"] != revision+1 || bytes.size()>MaxBytes) {
        *error=QStringLiteral("员工配置格式无效或容量已满。"); return false;
    }
    if (!QDir().mkpath(m_directory) || !safe(member)) { *error=QStringLiteral("员工配置存储路径无效。"); return false; }
    QLockFile lock(QDir(m_directory).filePath(member + ".lock"));
    if (!lock.tryLock(0)) { *error=QStringLiteral("员工配置正在更新，请稍后重试。"); return false; }
    const auto current=read(member,error);
    if (current.isEmpty()) return false;
    // 确认时仍采用乐观版本检查，不能用陈旧预览覆盖另一个会话的修改。
    if (current["revision"] != revision) { *error=QStringLiteral("员工配置版本已变化，请重新预览。"); return false; }
    QSaveFile file(QDir(m_directory).filePath(member + ".json"));
    file.setDirectWriteFallback(false);
    if (!file.open(QIODevice::WriteOnly) || !file.setPermissions(QFile::ReadOwner|QFile::WriteOwner)
        || file.write(bytes)!=bytes.size() || !file.commit()) {
        *error=QStringLiteral("员工配置保存失败。"); return false;
    }
    return true;
}

QJsonObject EmployeeConfigurationStore::visible(const QJsonObject &record, const QString &team, const QString &project) {
    if (!valid(record)) return {};
    QJsonArray memories;
    for (const auto &value : record["memories"].toArray()) {
        const auto memory=value.toObject();
        const int scope=memory["scope"].toInt();
        if ((scope==int(EmployeeMemoryScope::Employee) && memory["owner"]==record["member"])
            || (scope==int(EmployeeMemoryScope::Team) && memory["owner"]==team)
            || (scope==int(EmployeeMemoryScope::Project) && memory["owner"]==project)) memories.append(memory);
    }
    auto result=record;
    result["memories"]=memories;
    return result;
}
}
