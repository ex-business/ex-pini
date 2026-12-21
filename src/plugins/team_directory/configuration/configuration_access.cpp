#include "application/project/workspace_binding.h"
#include "configuration_defaults.h"
#include "plugins/team_directory/runtime_helpers.h"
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
    // 团队配置沿用任职绑定的项目权限。未绑定项目的建队助手仍在只读环境运行。
    const bool boundTeam = kind == 1 && !configuration::isSetup(identity) &&
                           !identity["binding"].toString().isEmpty();
    if (!boundTeam && !configuration::plannerKind(kind)) return {};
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
    // 只有本地项目助手可补绑首个工作区，不为受限员工或归档工作区提供旁路。
    result["canBind"] = planner && project->workspaces.isEmpty() && chat.projects()->writable()
                        && m_directory.error().isEmpty() && m_error.isEmpty();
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

QVariantMap TeamRuntime::bindPlanningFolder(const QString &session, const QUrl &folder) {
    m_directory.reload();
    reload();
    auto &chat = m_host.chat;
    auto *nav = chat.projects();
    const QFileInfo dir(folder.toLocalFile());
    const auto path = dir.canonicalFilePath();
    const auto reason = QStringLiteral("请检查工作区和写入授权。");
    if (!planningAccess(session)["canBind"].toBool() || chat.agent()->busy() || !nav->saveCatalog ||
        !folder.isLocalFile() || !folder.host().isEmpty() || !dir.isAbsolute() || path.isEmpty() ||
        !dir.isDir() || !dir.isReadable() || !dir.isWritable() || nav->organizingBusy(path))
        return denied(reason);
    const auto projectId = chat.agent()->networkSessionIdentity(session)["project"].toString();
    const auto binding = makeWorkspaceBinding(nav->catalog, path);
    if (binding.state != WorkspaceState::Active) return denied(reason);
    for (auto &project : nav->catalog.projects) {
        if (project.id != projectId || !project.workspaces.isEmpty()) continue;
        // 原地保存目录，不触发导航的 openGroup，否则会离开当前会话并丢失输入焦点。
        project.workspaces.append(binding);
        if (!nav->saveCatalog()) {
            project.workspaces.removeLast();
            return denied(reason);
        }
        emit nav->catalogChanged();
        const auto result = selectPlanningAccess(session, WorkspaceWrite, binding.id, path);
        // 目录已持久化，若切换时授权变化，明确区分两步结果。
        if (result.contains("error"))
            return denied(QStringLiteral("目录已绑定，未启用写入。请重新检查当前会话的权限。"));
        return result;
    }
    return denied(reason);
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
