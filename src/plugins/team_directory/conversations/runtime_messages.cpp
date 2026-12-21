#include "plugins/network_workers/protocol.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/team_runtime.h"
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QScopeGuard>
#include <QStandardPaths>
#include <QUuid>
namespace exagent::teams {
using namespace runtime_detail;
QString TeamRuntime::sendMessage(const QVariantMap &request) {
    const auto p = QJsonObject::fromVariantMap(request);
    const QSet<QString> fields{"id", "sender", "recipient", "text"};
    for (auto it = p.begin(); it != p.end(); ++it)
        if (!fields.contains(it.key())) {
            m_error = QStringLiteral("成员消息包含未知字段。");
            emit changed();
            return {};
        }
    reload();
    const auto source = find(m_data, "bindings", p["sender"].toString()),
               target = find(m_data, "bindings", p["recipient"].toString());
    LocalAssignmentContext a, b;
    if (!text(p["text"], 8192) || !validateBinding(source, &a, &m_error) ||
        !validateBinding(target, &b, &m_error)) {
        if (m_error.isEmpty())
            m_error = QStringLiteral("消息需要有效收发任职和正文。");
        emit changed();
        return {};
    }
    if (a.execution.teamId != b.execution.teamId || a.projectId != b.projectId) {
        m_error = QStringLiteral("首版本地通信仅允许同团队同项目，禁止跨团队串入上下文。");
        emit changed();
        return {};
    }
    if (!context(source["assignment"].toString(), source["grant"].toString(), a.workspaceId,
                 "conversation.send", &a, &m_error) ||
        !context(target["assignment"].toString(), target["grant"].toString(), a.workspaceId,
                 "conversation.read", &b, &m_error)) {
        emit changed();
        return {};
    }
    const auto id = p["id"].isUndefined() ? uuid() : p["id"].toString();
    if (QUuid(id).isNull()) {
        m_error = QStringLiteral("消息幂等标识无效。");
        emit changed();
        return {};
    }
    const auto prior = find(m_data, "messages", id);
    if (!prior.isEmpty()) {
        if (prior["sender"] == source["id"] && prior["recipient"] == target["id"] &&
            prior["text"] == p["text"])
            return id;
        m_error = QStringLiteral("消息幂等标识已用于其他内容。");
        emit changed();
        return {};
    }
    QJsonObject row{{"id", id},
                    {"sender", source["id"]},
                    {"recipient", target["id"]},
                    {"team", a.execution.teamId},
                    {"project", a.projectId},
                    {"text", p["text"]},
                    {"state", 0},
                    {"createdAt", now()}};
    if (!commit([&](QJsonObject &root, QString *) {
            auto messages = root["messages"].toArray();
            messages.append(row);
            root["messages"] = messages;
            return true;
        }))
        return {};
    return id;
}

bool TeamRuntime::acknowledge(const QString &id, const QString &recipient) {
    return commit([&](QJsonObject &root, QString *error) {
        auto message = find(root, "messages", id);
        const auto binding = find(root, "bindings", recipient);
        LocalAssignmentContext ctx;
        if (message.isEmpty() || message["recipient"] != recipient) {
            *error = QStringLiteral("消息不存在或接收任职不匹配。");
            return false;
        }
        if (!validateBinding(binding, &ctx, error))
            return false;
        message["state"] = 1;
        return replace(root, "messages", message);
    });
}
} // namespace exagent::teams
