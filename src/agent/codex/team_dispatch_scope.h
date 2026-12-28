#pragma once
#include <QCryptographicHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QFileInfo>
#ifdef Q_OS_UNIX
#include <sys/stat.h>
#endif

namespace exagent::codex::guard {
// 调度与握手结束时使用同一物理目录身份，不把工作区正常的文件写入当作目录变化。
inline QString directoryId(const QString &path) {
#ifdef Q_OS_UNIX
    struct stat info{};
    if (::stat(QFile::encodeName(path).constData(), &info) != 0 || !S_ISDIR(info.st_mode)) return {};
    return QString::number(info.st_dev) + ":" + QString::number(info.st_ino);
#else
    return QFileInfo(path).canonicalFilePath().toCaseFolded();
#endif
}

// 只比较宿主已核权的任职链。不能用整个目录的修订号阻断另一个项目，
// 也不能因改名或修改下批次技能而改变已冻结的模型输入。
inline QString dispatchStamp(const QJsonObject &directory, const QJsonObject &binding)
{
    const auto lookup = [&](const char *collection, const QJsonValue &id) {
        QJsonObject found;
        if (id.toString().isEmpty()) return found;
        for (const auto &item : directory[collection].toArray()) {
            auto row = item.toObject();
            if (row["id"] != id) continue;
            if (!found.isEmpty()) return QJsonObject{};
            for (auto key : {"name","responsibility","skills","adapter","model","capacity"}) row.remove(key);
            found = row;
        }
        return found;
    };
    const auto assignment = lookup("assignments",binding["assignment"]);
    const auto endpoint = lookup("endpoints",assignment["endpointId"]);
    const auto member = lookup("members",assignment["memberId"]);
    const auto team = lookup("teams",member["teamId"]);
    const auto position = lookup("positions",member["positionId"]);
    const auto grade = lookup("grades",member["gradeId"]);
    const auto grant = lookup("grants",binding["grant"]);
    const auto project = lookup("bindings",grant["bindingId"]);
    const QJsonArray chain{binding,assignment,endpoint,member,team,position,grade,grant,project};
    for (const auto &row : chain)
        if (row.toObject().isEmpty()) return {};
    return QString::fromLatin1(QCryptographicHash::hash(QJsonDocument(chain).toJson(QJsonDocument::Compact),
                                                       QCryptographicHash::Sha256).toHex());
}
} // namespace exagent::codex::guard
