#pragma once
#include "assignment_resolver.h"
#include "domain/project/project_catalog.h"
#include <QJsonArray>
#include <QVariantMap>

namespace exagent::teams::configuration {
inline QString model() { return QStringLiteral("gpt-6.3-astra"); }
inline QString setupKey() { return QStringLiteral("local-team-setup"); }
inline bool isSetup(const QVariantMap &identity) {
    return identity["kind"].toInt() == 1 && identity["binding"] == setupKey();
}
inline QString profileModel(const QVariantMap &profile) {
    const auto configured = profile["model"].toString();
    return configured.isEmpty() && profile["id"] == "system" && profile["kind"].toInt() == 1
        ? model() : configured;
}
inline QString expectedModel(const QVariantMap &identity, const LocalAssignmentContext &ctx) {
    return ctx.execution.model.adapter == "codex" && identity["configurationModel"] == model()
        ? model() : ctx.execution.model.modelId;
}
// 有项目关系（即使停用）就不能利用建队入口绕开任职权限。
inline bool unbound(const QJsonObject &data, const QString &team) {
    if (team.isEmpty() || !data["bindings"].isArray()) return false;
    for (const auto &v : data["bindings"].toArray())
        if (v.toObject()["teamId"] == team) return false;
    for (const auto &v : data["teams"].toArray())
        if (v.toObject()["id"] == team) return true;
    return false;
}
inline bool validSetup(const QVariantMap &identity, const QJsonObject &data, const QVariantMap &location,
                       const QVariantMap &settings, LocalAssignmentContext *ctx) {
    const auto owner = identity["owner"].toString();
    if (!isSetup(identity) || !unbound(data,owner) || location["project"] != ProjectCatalog::inboxId() ||
        !location["workspace"].toString().isEmpty() || settings["profile"] != "system" ||
        settings["model"] != model() || settings["adapter"] != "codex" || settings["write"] != 0 ||
        settings["tools"] != 0 || settings["fullAccess"] != 0 || settings["autoSwitch"] != 0)
        return false;
    ctx->projectId = ProjectCatalog::inboxId();
    ctx->capability = setupKey();
    ctx->execution.teamId = owner;
    return true;
}
}
