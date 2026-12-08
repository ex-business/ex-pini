#include "agent/cli/session_binding.h"
#include "application/chat/chat_controller.h"
#include <QCryptographicHash>
#include <QFileInfo>
#include <QJsonDocument>
#include <QScopeGuard>
#include <QUuid>
namespace exagent {
QString ChatController::employeeConversation(const QString &binding) const {
    // 员工聊天按任职工作区绑定复用，不能把某次任务的执行会话当作长期主会话。
    for (const auto &session : m_sessions)
        if (session.history.value("inputExtensions").toMap().value("employee-chat").toMap()
                .value("binding").toString() == binding)
            return session.id;
    return {};
}
QString ChatController::configurationConversation(int kind, const QString &owner, const QString &binding) const {
    // 配置沟通独立于员工和任务会话；项目任职上下文变化不能共用历史权限。
    for (const auto &session : m_sessions) {
        const auto identity = session.history.value("inputExtensions").toMap().value("configuration-chat").toMap();
        if (identity.value("kind").toInt() == kind && identity.value("owner").toString() == owner &&
            identity.value("binding").toString() == binding)
            return session.id;
    }
    return {};
}
bool ChatController::promoteRequirementConversation(const QString &id, const QString &requirement, const QString &name, QString *error) {
    for (auto &session : m_sessions) if (session.id == id) {
        auto extensions=session.history.value("inputExtensions").toMap();
        auto identity=extensions.value("configuration-chat").toMap();
        if (identity.value("kind").toInt()==3 && identity.value("owner")==requirement) return true;
        if (!m_storageWritable || identity.value("kind").toInt()!=4 || identity.value("owner")!=session.projectId) break;
        const auto before=session;
        // 需求落盘后升级同一会话归属，保留全部消息、草稿和执行器，不复制出第二条聊天。
        identity.insert("originOwner",session.projectId); identity.insert("kind",3); identity.insert("owner",requirement);
        extensions.insert("configuration-chat",identity);session.history.insert("inputExtensions",extensions);
        session.title=(QStringLiteral("需求 · ")+name).left(120);
        if (!saveNow(error)) {session=before;return false;}
        refreshSessions(); emit sessionChanged(); return true;
    }
    *error=QStringLiteral("需求会话归属已变化，无法关联。");return false;
}
QVariantMap ChatController::employeeConversationOwners() const {
    QVariantMap result;
    for (const auto &session : m_sessions) {
        const auto identity = session.history.value("inputExtensions").toMap().value("employee-chat").toMap();
        if (!identity.isEmpty()) result.insert(session.id, QVariantMap{{"member", identity["member"]},
            {"project", session.projectId}, {"binding", identity["binding"]}});
    }
    return result;
}
void ChatController::setTeamRuntime(QObject *value) {
    m_teamRuntime = value;
    if (value)
        connect(value, &QObject::destroyed, this, [this] { emit teamRuntimeChanged(); });
    emit teamRuntimeChanged();
}
QString AgentController::submitTeamDispatch(const QString &session, const QString &text,
                                            const QString &dispatch) {
    if (QUuid(dispatch).isNull() || m_teamDispatches.contains(session) ||
        !teamDispatchRun(session, dispatch).isEmpty())
        return {};
    m_teamDispatches.insert(session, dispatch);
    const auto cleanup = qScopeGuard([this, session] { m_teamDispatches.remove(session); });
    submitIndependent(session, text);
    return teamDispatchRun(session, dispatch);
}
QString AgentController::teamDispatchRun(const QString &session, const QString &dispatch) const {
    const auto *target = find(session);
    if (!target)
        return {};
    for (const auto &message : target->messages)
        if (message.role == MessageRole::Notice && message.activity.value("serviceId") == "codex-agent" &&
            message.activity.value("teamDispatch") == dispatch)
            return message.id;
    return {};
}
QString ChatController::createTeamConversation(const QString &project, const QString &workspace,
                                               const QString &title, QString *error, const QVariantMap &initialExtensions) {
    if (error)
        error->clear();
    const auto *binding = m_projects.catalog.workspace(project, workspace);
    if (!m_storageWritable || !binding || binding->state != WorkspaceState::Active ||
        title.trimmed().isEmpty() || title.size() > 120) {
        if (error)
            *error = QStringLiteral("团队会话需要可写的活动项目工作区。");
        return {};
    }
    ChatSession session;
    session.id = QUuid::createUuid().toString(QUuid::WithoutBraces);
    session.projectId = project;
    session.workspaceId = workspace;
    session.title = title;
    // 初始归属与会话一次保存，磁盘失败不能留下下次恢复无法识别的孤立会话。
    if (!initialExtensions.isEmpty()) session.history.insert("inputExtensions", initialExtensions);
    // 后台建会话只追加，不改变当前会话下标、草稿、阅读位置与目录选择。
    m_sessions.append(session);
    if (!saveNow(error)) {
        m_sessions.removeLast();
        return {};
    }
    refreshSessions();
    return session.id;
}
QVariantMap AgentController::teamSessionSettings(const QString &id) const {
    const auto *session = find(id);
    if (!session)
        return {};
    const auto source = session->history.value("terminalSource").toMap();
    const auto config = source.isEmpty() ? session->agent : session->history.value("nativeAgent").toMap();
    const auto *workspace = m_catalog.workspace(session->projectId, session->workspaceId);
    const auto cwd =
        source.isEmpty() ? (workspace ? workspace->path : QString{}) : source.value("cwd").toString();
    QJsonObject nativeIdentity;
    if (!source.isEmpty()) {
        for (const auto &key : {"provider", "id", "file", "cwd"})
            nativeIdentity[key] = QJsonValue::fromVariant(source.value(key));
        nativeIdentity["program"] = config.value("program").toString();
    }
    const auto sourceDigest = QString::fromLatin1(
        QCryptographicHash::hash(QJsonDocument(nativeIdentity).toJson(QJsonDocument::Compact),
                                 QCryptographicHash::Sha256)
            .toHex());
    return {{"adapter", botExecutionKind(id)},
            {"model", config.value("model")},
            {"executionCwd", QFileInfo(cwd).canonicalFilePath()},
            {"sourceDigest", sourceDigest},
            {"profile", source.isEmpty() ? accounts::reference(config) : QString{}},
            {"write", config.value("write").toBool() ? 1 : 0},
            {"tools", config.value("terminalPolicy").toInt()},
            {"fullAccess", config.value("fullAccess").toBool() ? 1 : 0},
            {"autoSwitch", config.value("autoAccountSwitch").toInt()},
            {"ready", !activeSession(id) && !m_syncing.contains(id) && !authenticating() &&
                              (!source.isEmpty() || m_profiles.usageReady())
                          ? 1
                          : 0}};
}
bool AgentController::configureTeamConversation(const QString &id, const QString &adapter,
                                                const QString &model, const QString &profileId, bool write,
                                                bool tools, QString *error) {
    if (error)
        error->clear();
    auto fail = [error](const QString &why) {
        if (error)
            *error = why;
        return false;
    };
    auto *session = find(id);
    // 只配置尚未使用的新会话，不覆盖用户历史，不暂时切换桌面选中项。
    if (!session || !m_repository.writable() || !session->messages.isEmpty() || activeSession(id) ||
        !session->history.value("terminalSource").toMap().isEmpty() || !session->agent.isEmpty() ||
        model.trimmed().isEmpty() || model.size() > 128)
        return fail(QStringLiteral("仅能为未使用的专属团队会话配置执行器。"));
    const auto profile = m_profiles.profile(profileId);
    if (profile.isEmpty() || profile["enabled"] != 1 ||
        (adapter == "codex" && profile["kind"] != 1 && profile["kind"] != 2) ||
        (adapter == "openai" && profile["kind"] != 3) ||
        (adapter == "model_gateway" && profile["kind"] != 6) || (adapter != "codex" && adapter != "openai" && adapter != "model_gateway"))
        return fail(QStringLiteral("请选择与职级 Agent 类型一致的已启用账号。"));
    const auto before = session->agent;
    session->agent = {{"account", profile["kind"].toInt()},
                      {"accountProfile", profileId},
                      {"model", model.trimmed()},
                      {"credentialFile", profile["credentialFile"].toString()},
                      {"write", write},
                      {"fullAccess", false},
                      {"terminalPolicy", tools ? 1 : 0},
                      {"autoAccountSwitch", 0}};
    if (!save()) {
        session->agent = before;
        return fail(QStringLiteral("团队执行配置保存失败。"));
    }
    emit changed();
    return true;
}
} // namespace exagent
