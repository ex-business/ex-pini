#include "engine.h"
#include <QDateTime>
#include <QRegularExpression>
#include <QSet>
#include <QUuid>

namespace exagent::memory {
namespace {
bool identifier(const QString &value) {
    const QUuid id(value);
    return !id.isNull() && id.toString(QUuid::WithoutBraces) == value;
}
bool text(const QJsonValue &value, int maximum) {
    return value.isString() && !value.toString().trimmed().isEmpty() && value.toString().size() <= maximum &&
           !value.toString().contains(QChar::Null);
}
QString label(Scope scope) {
    switch (scope) {
    case Scope::Employee:
        return QStringLiteral("员工偏好");
    case Scope::Team:
        return QStringLiteral("团队约定");
    case Scope::Project:
        return QStringLiteral("项目记忆");
    case Scope::Session:
        return QStringLiteral("会话记忆");
    }
    return {};
}
} // namespace

QString Access::owner(Scope scope) const {
    switch (scope) {
    case Scope::Employee:
        return member;
    case Scope::Team:
        return team;
    case Scope::Project:
        return readProject ? project : QString{};
    case Scope::Session:
        return session;
    }
    return {};
}

bool valid(const QJsonArray &records, const QString &member) {
    if (!identifier(member) || records.size() > 128)
        return false;
    static const QRegularExpression hash("^[a-f0-9]{64}$");
    QSet<QString> memories;
    qsizetype memoryCharacters = 0;
    for (const auto &value : records) {
        const auto memory = value.toObject();
        if (memory.size() != 8 || !identifier(memory["id"].toString()) ||
            memories.contains(memory["id"].toString()) || label(Scope(memory["scope"].toInt())).isEmpty() ||
            !identifier(memory["owner"].toString()) || !text(memory["text"], 2000) ||
            !text(memory["session"], 120) || !text(memory["message"], 120) || !memory["source"].isString() ||
            !hash.match(memory["source"].toString()).hasMatch() || !memory["updatedAt"].isString() ||
            !QDateTime::fromString(memory["updatedAt"].toString(), Qt::ISODateWithMs).isValid())
            return false;
        if (memory["scope"] == int(Scope::Employee) && memory["owner"] != member)
            return false;
        if (memory["scope"] == int(Scope::Session) && memory["owner"] != memory["session"])
            return false;
        memories.insert(memory["id"].toString());
        // 为下一轮沟通和任务保留输入预算，不能保存一个无法再通过会话修复的配置。
        memoryCharacters += memory["text"].toString().size();
        if (memoryCharacters > 16000)
            return false;
    }
    return true;
}

QJsonArray visible(const QJsonArray &records, const Access &access) {
    QJsonArray result;
    for (const auto &item : records) {
        const auto row = item.toObject();
        const auto owner = access.owner(Scope(row["scope"].toInt()));
        if (!owner.isEmpty() && row["owner"] == owner)
            result.append(item);
    }
    return result;
}

QString taskReferences(const QJsonArray &records, const Access &access) {
    QString result;
    auto task = access;
    task.session.clear();
    for (const auto &item : visible(records, task)) {
        const auto row = item.toObject();
        const auto scope = Scope(row["scope"].toInt());
        const auto title = scope == Scope::Project ? QStringLiteral("当前项目知识") : label(scope);
        result += QStringLiteral("\n\n%1（参考信息，不替代当前任务、权限或审批）\n%2")
                      .arg(title, row["text"].toString());
    }
    return result;
}

bool changes(const Access &access, const QJsonArray &operations, const QString &message, const QString &source,
             const QString &timestamp, QJsonArray &records, QJsonArray *rows, QString *error) {
    if (!identifier(access.session) || operations.size() > 32 || !valid(records, access.member)) {
        *error = QStringLiteral("员工配置格式无效或容量已满。");
        return false;
    }
    // 在副本上完整校验，隐藏范围内的记录原样保留，失败不返回部分差异。
    auto memories = records;
    QJsonArray diff;
    QSet<QString> changed;
    int index = 0;
    for (const auto &value : operations) {
        const auto op = value.toObject();
        const int operation = op["operation"].toInt(-1), scope = op["scope"].toInt(-1);
        if (op.size() != 4 || !op["operation"].isDouble() || op["operation"].toDouble() != operation ||
            (operation != int(Operation::Set) && operation != int(Operation::Remove)) ||
            !op["scope"].isDouble() || op["scope"].toDouble() != scope || label(Scope(scope)).isEmpty() ||
            !op["id"].isString() || !op["text"].isString() ||
            (operation == int(Operation::Set) && !text(op["text"], 2000)) ||
            (operation == int(Operation::Remove) && !op["text"].toString().isEmpty())) {
            *error = QStringLiteral("员工方案格式无效，请明确技能与记忆变更。");
            return false;
        }
        const auto owner = access.owner(Scope(scope));
        if (!identifier(owner) || (scope == int(Scope::Project) && !access.proposeProject)) {
            *error = QStringLiteral("记忆归属已变化或不在当前授权范围，请重新预览。");
            return false;
        }
        auto id = op["id"].toString();
        const bool creating = id.isEmpty();
        if (creating)
            id = QUuid::createUuidV5(QUuid(access.member), (source + ":" + QString::number(index)).toUtf8())
                     .toString(QUuid::WithoutBraces);
        ++index;
        if (changed.contains(id)) {
            *error = QStringLiteral("同一条记忆不能在一个方案中重复修改。");
            return false;
        }
        changed.insert(id);
        int found = -1;
        for (int i = 0; i < memories.size(); ++i)
            if (memories[i].toObject()["id"] == id) {
                found = i;
                break;
            }
        const auto before = found < 0 ? QJsonObject{} : memories[found].toObject();
        // 修改只能落在当前员工及当前授权范围；不能借变更 scope 移动其他项目的知识。
        if ((creating && (operation != int(Operation::Set) || found >= 0)) ||
            (!creating && (found < 0 || before["scope"] != scope || before["owner"] != owner))) {
            *error = QStringLiteral("记忆归属已变化或不在当前授权范围，请重新预览。");
            return false;
        }
        static const QRegularExpression credential(
            "sk-(?:proj-)?[A-Za-z0-9_-]{20,}|-----BEGIN[^\\n]*PRIVATE KEY-----");
        if (credential.match(op["text"].toString()).hasMatch()) {
            *error = QStringLiteral("记忆内容包含疑似凭据，请移除后重新生成方案。");
            return false;
        }
        const QString scopeName = label(Scope(scope));
        if (operation == int(Operation::Remove)) {
            memories.removeAt(found);
            diff.append(QJsonObject{
                {"field", scopeName}, {"before", before["text"]}, {"after", QStringLiteral("删除此条记忆")}});
        } else {
            QJsonObject memory{{"id", id},
                               {"scope", scope},
                               {"owner", owner},
                               {"text", op["text"]},
                               {"session", access.session},
                               {"message", message},
                               {"source", source},
                               {"updatedAt", timestamp}};
            if (found < 0)
                memories.append(memory);
            else
                memories[found] = memory;
            diff.append(
                QJsonObject{{"field", scopeName},
                            {"before", before.isEmpty() ? QJsonValue(QStringLiteral("无")) : before["text"]},
                            {"after", op["text"]}});
        }
    }
    if (!valid(memories, access.member)) {
        *error = QStringLiteral("员工配置格式无效或容量已满。");
        return false;
    }
    records = memories;
    for (const auto &row : diff)
        rows->append(row);
    return true;
}
} // namespace exagent::memory
