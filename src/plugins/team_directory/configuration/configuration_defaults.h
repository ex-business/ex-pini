#pragma once
#include "plugins/team_directory/directory/assignment_resolver.h"
#include "domain/project/project_catalog.h"
#include <QJsonArray>
#include <QJsonObject>
#include <QUuid>
#include <QVariantMap>

namespace exagent::teams::configuration {
// 与设计器一致，显式来源优先。旧草稿仅用完全相同的已发布图回溯来源。
inline int draftSource(const QJsonObject &record) {
    if (record.contains("draftSource")) return record["draftSource"].toInt();
    const auto versions = record["versions"].toArray();
    for (auto i = versions.size(); i > 0; --i) {
        const auto release = versions.at(i - 1).toObject();
        if (release["graph"] == record["graph"]) return release["revision"].toInt();
    }
    return 0;
}
inline QString model() { return QStringLiteral("gpt-6.3-astra"); }
inline QString setupKey() { return QStringLiteral("local-team-setup"); }
inline QString projectKey() { return QStringLiteral("local-project-planner"); }
// 新需求确认后仍沿用原会话和项目，不能由模型指定目标团队。
inline bool plannerKind(int kind) {
    return kind == 2 || kind == 3 || kind == 4;
}
inline bool planner(const QVariantMap &identity) {
    const int kind = identity["kind"].toInt();
    return identity["binding"] == projectKey() && plannerKind(kind);
}
inline QString plannerTeam(const QString &session) {
    return QUuid::createUuidV5(QUuid("{c7f1485b-5536-4d68-b7d4-fe049a8ef207}"),
                               session.toUtf8()).toString(QUuid::WithoutBraces);
}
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
    const bool project = planner(identity);
    const auto expected = project ? (identity["kind"].toInt() == 3 ? identity["originOwner"].toString() : owner)
                                  : ProjectCatalog::inboxId();
    if ((project ? expected.isEmpty() || expected == ProjectCatalog::inboxId()
                 : !isSetup(identity) || !unbound(data, owner)) ||
        location["project"] != expected ||
        !location["workspace"].toString().isEmpty() || settings["profile"] != "system" ||
        settings["model"] != model() || settings["adapter"] != "codex" || settings["write"] != 0 ||
        settings["tools"] != 0 || settings["fullAccess"] != 0 || settings["autoSwitch"] != 0)
        return false;
    ctx->projectId = expected;
    ctx->capability = setupKey();
    if (!project) ctx->execution.teamId = owner;
    return true;
}
}
