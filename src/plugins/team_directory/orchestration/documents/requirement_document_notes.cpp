#include "requirement_document_notes.h"
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QLockFile>
#include <QSaveFile>
#include <QSet>
#include <QUuid>

namespace exagent::teams::orchestration {
namespace {
constexpr qint64 MaxBytes = 2 * 1024 * 1024;
constexpr int MaxNotes = 1024;
bool uuid(const QJsonValue &value) {
    return value.isString() && !QUuid(value.toString()).isNull()
        && QUuid(value.toString()).toString(QUuid::WithoutBraces) == value.toString();
}
bool text(const QJsonValue &value, int max, bool empty = false) {
    return value.isString() && (empty || !value.toString().trimmed().isEmpty())
        && value.toString().size() <= max && !value.toString().contains(QChar::Null);
}
bool valid(const QJsonObject &root) {
    if (root.size() != 2 || root["version"] != 1 || !root["notes"].isArray()
        || root["notes"].toArray().size() > MaxNotes) return false;
    QSet<QString> ids;
    for (const auto &value : root["notes"].toArray()) {
        const auto note = value.toObject();
        if (note.size() != 8 || !uuid(note["id"]) || ids.contains(note["id"].toString())
            || !uuid(note["requirement"]) || !text(note["project"], 120)
            || !note["revision"].isDouble() || note["revision"].toDouble() != note["revision"].toInt()
            || note["revision"].toInt() < 1 || note["revision"].toInt() > 64
            || !text(note["digest"],64) || note["digest"].toString().size() != 64
            || !text(note["quote"],1000,true) || !text(note["text"],2000)
            || !QDateTime::fromString(note["createdAt"].toString(),Qt::ISODateWithMs).isValid()) return false;
        ids.insert(note["id"].toString());
    }
    return true;
}
bool safe(const QString &directory) {
    return QDir::isAbsolutePath(directory) && !QFileInfo(directory).isSymLink()
        && !QFileInfo(QDir(directory).filePath("requirement-notes.json")).isSymLink()
        && !QFileInfo(QDir(directory).filePath("requirement-notes.lock")).isSymLink();
}
}
RequirementDocumentNotes::RequirementDocumentNotes(QString directory) : m_directory(std::move(directory)) {}
QString RequirementDocumentNotes::digest(const QJsonObject &version) {
    return QString::fromLatin1(QCryptographicHash::hash(QJsonDocument(version).toJson(QJsonDocument::Compact),
        QCryptographicHash::Sha256).toHex());
}
QJsonObject RequirementDocumentNotes::read(QString *error) const {
    error->clear();
    if (!safe(m_directory)) { *error=QStringLiteral("版本存储路径无效。"); return {}; }
    QFile file(QDir(m_directory).filePath("requirement-notes.json"));
    if (!file.exists()) return {{"version",1},{"notes",QJsonArray{}}};
    if (!file.open(QIODevice::ReadOnly)) { *error=QStringLiteral("版本看板存储不可读取。"); return {}; }
    const auto bytes=file.read(MaxBytes+1);
    QJsonParseError parse;
    const auto doc=QJsonDocument::fromJson(bytes,&parse);
    if (bytes.size()>MaxBytes || file.error()!=QFileDevice::NoError || parse.error!=QJsonParseError::NoError
        || !doc.isObject() || !valid(doc.object())) {
        *error=QStringLiteral("版本看板存储损坏，已保留原文件。"); return {};
    }
    return doc.object();
}
bool RequirementDocumentNotes::append(const QJsonObject &record, QString *error) const {
    error->clear();
    if (!safe(m_directory) || !QDir().mkpath(m_directory)) { *error=QStringLiteral("版本存储路径无效。"); return false; }
    QLockFile lock(QDir(m_directory).filePath("requirement-notes.lock"));
    if (!lock.tryLock(0)) { *error=QStringLiteral("版本看板正在更新，请稍后重试。"); return false; }
    auto root=read(error);
    if (root.isEmpty()) return false;
    auto notes=root["notes"].toArray();
    // 相同请求重复点击不新增记录；相同标识不同内容必须拒绝，防止静默覆盖。
    for (const auto &value : notes) if (value.toObject()["id"] == record["id"]) {
        auto before=value.toObject(), after=record;
        before.remove("createdAt"); after.remove("createdAt");
        if (before==after) return true;
        *error=QStringLiteral("文档批注参数无效。"); return false;
    }
    notes.append(record); root["notes"]=notes;
    const auto bytes=QJsonDocument(root).toJson(QJsonDocument::Compact);
    if (!valid(root) || bytes.size()>MaxBytes) { *error=QStringLiteral("版本内容无效或容量已满。"); return false; }
    QSaveFile file(QDir(m_directory).filePath("requirement-notes.json"));
    file.setDirectWriteFallback(false);
    if (!file.open(QIODevice::WriteOnly) || !file.setPermissions(QFile::ReadOwner|QFile::WriteOwner)
        || file.write(bytes)!=bytes.size() || !file.commit()) { *error=QStringLiteral("版本看板保存失败。"); return false; }
    return true;
}
}
