#include "configuration_defaults.h"
#include "runtime_helpers.h"
#include <QFileInfo>

namespace exagent::teams {
using namespace runtime_detail;
namespace {
enum Access { ReadOnly = 0, WorkspaceWrite = 1 };
QVariantMap denied(const QString &message) { return {{"error", message}}; }
}

QVariantMap TeamRuntime::planningAccess(const QString &session) {
    auto &chat = m_host.chat;
    if (session.isEmpty() || chat.previewMode() || chat.currentSessionId() != session)
        return {};
    auto *agent = chat.agent();
    const auto identity = agent->sessionExtension(session, "configuration-chat");
    const auto kind = identity["kind"].toInt();
    if (!configuration::plannerKind(kind)) return {};
    auto result = m_planningAccess.value(session, {{"mode", int(ReadOnly)}});
    result["session"] = session;
    QVariantList options;
    result["options"] = options;
    const auto settings = agent->teamSessionSettings(session);
    if (!writable() || settings["ready"] != 1 || settings["write"] != 0 ||
        settings["fullAccess"] != 0 || settings["tools"] != 0 || settings["autoSwitch"] != 0)
        return result;
    const auto location = agent->networkSessionIdentity(session);
    LocalAssignmentContext ctx;
    QString error;
    const bool planner = configuration::planner(identity);
    if (planner) {
        // 本地项目助手不继承其他项目或员工的目录。用户必须显式选择本项目的活动目录。
        if (!configuration::validSetup(identity, QJsonObject::fromVariantMap(m_directory.data()),
                                       location, settings, &ctx)) return result;
    } else {
        const auto binding = find(m_data, "bindings", identity["binding"].toString());
        LocalAssignmentContext allowed;
        if (!validateBinding(binding, &ctx, &error) || location["project"] != ctx.projectId ||
            location["workspace"] != ctx.workspaceId ||
            !context(binding["assignment"].toString(), binding["grant"].toString(),
                     ctx.workspaceId, "conversation.send", &allowed, &error) ||
            !context(binding["assignment"].toString(), binding["grant"].toString(),
                     ctx.workspaceId, "conversation.read", &allowed, &error)) return result;
        // 任职会话沿用任务执行器的授权范围，不能靠切换模式取得新能力。
        if (settings["adapter"] == "openai" || settings["adapter"] == "model_gateway") {
            if (!context(binding["assignment"].toString(), binding["grant"].toString(),
                         ctx.workspaceId, "repository.write", &allowed, &error)) return result;
        } else if (!nativeWriteAllowed(binding, &error)) return result;
    }
    QJsonObject summary;
    if (!configurationOwner(kind, identity["owner"].toString(), ctx, &summary, &error)) return result;
    const auto *project = chat.projects()->catalog.find(ctx.projectId);
    if (!project || project->kind() != ProjectKind::Normal) return result;
    for (const auto &workspace : project->workspaces) {
        if (workspace.id.isEmpty() || (!planner && workspace.id != ctx.workspaceId) ||
            !chat.projects()->available(ctx.projectId, workspace.id) ||
            workspace.launch.value("host", "local") != "local") continue;
        const QFileInfo dir(workspace.path);
        if (!dir.isAbsolute() || !dir.isDir() || !dir.isWritable()) continue;
        const auto path = dir.canonicalFilePath();
        // 绑定时保存的是规范路径，目录或上级被替换成链接后必须重新绑定。
        if (!path.isEmpty() && path == workspace.path)
            options.append(QVariantMap{{"workspace", workspace.id}, {"path", path}});
    }
    result["options"] = options;
    return result;
}

QVariantMap TeamRuntime::selectPlanningAccess(const QString &session, int mode,
                                              const QString &workspace, const QString &path) {
    m_directory.reload();
    reload();
    const auto current = planningAccess(session);
    if (current.isEmpty() || m_host.chat.agent()->busy())
        return denied(QStringLiteral("请核对当前会话和执行状态。"));
    if (mode == ReadOnly && workspace.isEmpty() && path.isEmpty()) {
        // 显式选择过的有效目录可继续只读，便于同一 Codex 线程降权续聊。失效时解除临时目录。
        const QVariantMap target{{"workspace", current["workspace"]}, {"path", current["path"]}};
        if (current["options"].toList().contains(target))
            m_planningAccess[session]["mode"] = int(ReadOnly);
        else
            m_planningAccess.remove(session);
    } else if (mode == WorkspaceWrite && m_directory.error().isEmpty() && m_error.isEmpty() &&
               current["options"].toList().contains(QVariantMap{{"workspace", workspace}, {"path", path}})) {
        m_planningAccess.insert(session, {{"mode", int(WorkspaceWrite)}, {"workspace", workspace}, {"path", path}});
    } else {
        return denied(QStringLiteral("请检查工作区和写入授权。"));
    }
    emit planningAccessChanged();
    return planningAccess(session);
}
} // namespace exagent::teams
