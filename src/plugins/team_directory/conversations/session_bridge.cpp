#include "plugins/team_directory/configuration/configuration_defaults.h"
#include "agent/cli/session_binding.h"
#include "application/chat/chat_controller.h"
#include <QCryptographicHash>
#include <QFileInfo>
#include <QJsonDocument>
#include <QScopeGuard>
#include <QUuid>
namespace exagent {
QString ChatController::triggerConversation(const QString &identity) const {
    for(const auto &session:m_sessions)
        if(session.history.value("inputExtensions").toMap().value("trigger-route").toMap().value("identity")==identity)return session.id;
    return {};
}
bool ChatController::triggerSessionMatches(const QString &id,const QString &identity,const QString &trigger,const QString &binding,const QString &project,const QString &workspace) const {
    for(const auto &session:m_sessions)if(session.id==id) {
        const auto extension=session.history.value("inputExtensions").toMap().value("trigger-route").toMap();
        return session.projectId==project && session.workspaceId==workspace && extension.value("identity")==identity && extension.value("trigger")==trigger && extension.value("binding")==binding;
    }
    return false;
}
bool ChatController::publishTriggerMessage(const QString &id,const QString &event,const QString &text,int role,QString *error) {
    if(role!=1 && role!=4){*error=QStringLiteral("触发消息类型无效。");return false;}
    for(auto &session:m_sessions)if(session.id==id) {
        const auto messageId=QUuid::createUuidV5(QUuid(event),QByteArray::number(role)).toString(QUuid::WithoutBraces);
        for(const auto &m:session.messages)if(m.id==messageId)return true;
        const auto before=session;
        ChatMessage message;message.id=messageId;message.role=MessageRole(role);message.content=text.left(65536);
        message.activity={{"triggerEvent",event}};
        session.messages.append(message);session.updatedAt=QDateTime::currentDateTimeUtc();
        if(!saveNow(error)){session=before;return false;}
        if(currentSessionId()==id)m_messages.upsertServiceMessage(message);
        emit conversationRowChanged(id,messageId);return true;
    }
    *error=QStringLiteral("触发会话不存在。");return false;
}
namespace {
// 草稿选择仅用于确定下一条消息的意图，不能代替请求版本和权限校验。
enum class ParticipationDraftMode { Discussion = 0, Reply = 1 };
constexpr auto draftModeKey = "participationDraftMode";
}

QString ChatController::participationDraftRequest(const QString &id) const {
    for (const auto &session : m_sessions) {
        if (session.id != id) continue;
        if (session.history.value(draftModeKey).toInt() != int(ParticipationDraftMode::Reply)) return {};
        return session.history.value("inputExtensions").toMap().value("human-participation")
            .toMap().value("request").toString();
    }
    return {};
}

bool ChatController::setParticipationDraft(const QString &id, const QString &request, bool tagged,
                                           bool initialize, QString *error) {
    for (auto &session : m_sessions) {
        if (session.id != id || request.isEmpty()) continue;
        const auto extension = session.history.value("inputExtensions").toMap().value("human-participation").toMap();
        if (extension.value("request").toString() != request) break;
        // 重新打开通知不能覆盖显式取消。旧版未记录标签，已有草稿只按普通讨论恢复。
        if (initialize && session.history.contains(draftModeKey)) return true;
        if (initialize && !session.draft.isEmpty()) tagged = false;
        const int mode = int(tagged ? ParticipationDraftMode::Reply : ParticipationDraftMode::Discussion);
        if (session.history.value(draftModeKey).toInt() == mode && session.history.contains(draftModeKey)) return true;
        const auto before = session.history;
        session.history.insert(draftModeKey, mode);
        if (saveNow(error)) return true;
        session.history = before;
        m_saveTimer.start();
        setError(*error);
        return false;
    }
    *error = QStringLiteral("人工参与会话归属已变化。");
    return false;
}

QString ChatController::participationConversation(const QString &request) const {
    for(const auto &session:m_sessions)
        if(session.history.value("inputExtensions").toMap().value("human-participation").toMap().value("request")==request)
            return session.id;
    return {};
}
bool ChatController::participationSessionMatches(const QString &id,const QString &request,const QString &binding,const QString &project,const QString &workspace) const {
    for(const auto &session:m_sessions)if(session.id==id) {
        const auto extension=session.history.value("inputExtensions").toMap().value("human-participation").toMap();
        return session.projectId==project && session.workspaceId==workspace && extension.value("request")==request && extension.value("binding")==binding;
    }
    return false;
}
QJsonArray ChatController::participationReplies(const QString &id,const QString &request) const {
    QJsonArray rows;
    for(const auto &session:m_sessions)if(session.id==id) {
        // 同一用户消息后的运行标记确定回合归属，下一条用户消息就是硬边界。
        // 最多返回协议容量内的32条意见，不扫描其他会话或导出工具正文。
        for(qsizetype i=0;i<session.messages.size() && rows.size()<32;++i) {
            const auto &user=session.messages[i];
            const auto tag=user.activity.value("human-participation").toMap();
            if(user.role!=MessageRole::User || tag.value("request")!=request)continue;
            QJsonObject row{{"message",user.id},{"text",user.content},{"source",tag.value("source").toString()},
                {"revision",tag.value("revision").toInt()},{"createdAt",user.createdAt.toUTC().toString(Qt::ISODateWithMs)},
                {"run",""},{"state",1},{"result",""}};
            const ChatMessage *marker=nullptr;
            QString answer;
            for(qsizetype j=i+1;j<session.messages.size();++j) {
                const auto &m=session.messages[j];
                if(m.role==MessageRole::User)break;
                if(m.role==MessageRole::Notice && m.activity.value("serviceId")=="codex-agent") {
                    if(marker)break;
                    marker=&m;row["run"]=m.id;
                } else if(marker && m.role==MessageRole::Assistant) answer=m.content;
            }
            if(marker) {
                row["state"]=marker->status==MessageStatus::Running?2:marker->status==MessageStatus::Complete?3:5;
                row["result"]=answer.left(8193);
            }
            rows.append(row);
        }
        break;
    }
    return rows;
}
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
                                            const QString &dispatch, const QString &tree, int effort, bool planning,
                                            const QJsonObject &reuse) {
    bool conflict = false;
    if (QUuid(dispatch).isNull() || m_teamDispatches.contains(session) ||
        !teamDispatchRun(session, dispatch, &conflict).isEmpty() || conflict)
        return {};
    // 推理强度只属于本轮批次，不能写回员工的常驻会话或影响下一项任务。
    if (effort < 0 || effort > 3 || (effort && botExecutionKind(session) != "codex")) return {};
    if (reuse.contains("experience") && (!effort || !tree.isEmpty() || reuse.contains("key"))) return {};
    m_teamDispatches.insert(session, dispatch);
    if (planning) m_teamPlanning.insert(session);
    m_teamEfforts.insert(session, effort);
    // 拆分和写入均需携带单项授权；仅隔离历史的标记不允许借用连接。
    if (reuse.contains("experience") || reuse["isolateExperience"]==1)
        m_teamReuse.insert(session,reuse);
    else if (effort && !planning && tree.isEmpty() && !reuse.isEmpty()) m_teamReuse.insert(session,reuse);
    // 拆分与写任务也要复核经理，单独保留防护字段，不能因此启用连接复用。
    if (reuse.contains("managerGuard"))
        m_teamReuse[session].insert("managerGuard",reuse["managerGuard"]);
    const auto cleanup = qScopeGuard([this, session] {
        m_teamDispatches.remove(session);
        m_teamPlanning.remove(session);
        m_teamEfforts.remove(session);
        m_teamReuse.remove(session);
    });
    // 仅团队调度的本轮执行使用隔离路径，持久会话仍绑定原项目。
    if (tree.isEmpty()) submitIndependent(session, text);
    else if (!QFileInfo(tree).canonicalFilePath().isEmpty() && QFileInfo(tree).canonicalFilePath()==tree)
        submitTo(session,text,tree,{},true);
    return teamDispatchRun(session, dispatch);
}
QString AgentController::teamDispatchRun(const QString &session, const QString &dispatch, bool *conflict) const {
    if (conflict) *conflict = false;
    if (dispatch.isEmpty()) return {};
    QString run;
    const auto *target = find(session);
    if (!target)
        return {};
    for (const auto &message : target->messages)
        if (message.role == MessageRole::Notice && message.activity.value("serviceId") == "codex-agent" &&
            message.activity.value("teamDispatch") == dispatch) {
            // 同一派发只能对应一个运行，不能根据消息顺序选择回执。
            if (QUuid(message.id).isNull() || (!run.isEmpty() && run != message.id)) {
                if (conflict) *conflict = true;
                return {};
            }
            run = message.id;
        }
    return run;
}
// 仅自主初始化会话使用固定标识，审批、员工聊天和普通手动绑定均不参与复用。
static QString setupSessionId(const QVariantMap &extensions) {
    const auto team = extensions.value("micro-team").toMap();
    const QUuid binding(team.value("binding").toString());
    if (extensions.size() != 1 || team.size() != 2 || team.value("setup") != 1 || binding.isNull())
        return {};
    return QUuid::createUuidV5(binding, QByteArrayLiteral("setup-session")).toString(QUuid::WithoutBraces);
}

QString ChatController::createTeamConversation(const QString &project, const QString &workspace,
                                               const QString &title, QString *error, const QVariantMap &initialExtensions) {
    if (error)
        error->clear();
    const auto *binding = m_projects.catalog.workspace(project, workspace);
    // 仅本机建队会话允许使用未归档的独立空目录，项目和员工会话仍须活动工作区。
    const auto config = initialExtensions.value("configuration-chat").toMap();
    const auto *target = m_projects.catalog.find(project);
    // 本机项目助手同样只用独立聊天目录，绝不继承项目工作区。
    const bool planner = teams::configuration::planner(config) && config["kind"].toInt() != 3 &&
                         config["owner"] == project && target && target->kind() == ProjectKind::Normal &&
                         project != ProjectCatalog::inboxId();
    const bool setup = (planner || (teams::configuration::isSetup(config) && project == ProjectCatalog::inboxId()))
                       && workspace.isEmpty() && initialExtensions.size() == 1;
    if (!m_storageWritable || (!setup && (!binding || binding->state != WorkspaceState::Active)) ||
        title.trimmed().isEmpty() || title.size() > 120) {
        if (error)
            *error = QStringLiteral("团队会话需要可写的活动项目工作区。");
        return {};
    }
    ChatSession session;
    const auto owned = setupSessionId(initialExtensions);
    if (!owned.isEmpty()) {
        bool found = false;
        for (const auto &saved : std::as_const(m_sessions)) {
            const auto ext = saved.history.value("inputExtensions").toMap();
            if (saved.id != owned && setupSessionId(ext) != owned) continue;
            if (found || saved.id != owned || saved.projectId != project || saved.workspaceId != workspace ||
                !saved.messages.isEmpty() || ext != initialExtensions || saved.history.contains("terminalSource")) {
                if (error) *error = QStringLiteral("初始化会话归属已改变或已使用，未继续绑定。");
                return {};
            }
            found = true;
        }
        if (found) return owned;
    }
    session.id = owned.isEmpty() ? QUuid::createUuid().toString(QUuid::WithoutBraces) : owned;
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
        !session->history.value("terminalSource").toMap().isEmpty() ||
        model.trimmed().isEmpty() || model.size() > 128)
        return fail(QStringLiteral("仅能为未使用的专属团队会话配置执行器。"));
    const auto profile = m_profiles.profile(profileId);
    if (profile.isEmpty() || profile["enabled"] != 1 ||
        (adapter == "codex" && profile["kind"] != 1 && profile["kind"] != 2) ||
        (adapter == "openai" && profile["kind"] != 3) ||
        (adapter == "model_gateway" && profile["kind"] != 6) || (adapter != "codex" && adapter != "openai" && adapter != "model_gateway"))
        return fail(QStringLiteral("请选择与职级 Agent 类型一致的已启用账号。"));
    const auto before = session->agent;
    const QVariantMap expected{{"account", profile["kind"].toInt()},
                      {"accountProfile", profileId},
                      {"model", model.trimmed()},
                      {"credentialFile", profile["credentialFile"].toString()},
                      {"write", write},
                      {"fullAccess", false},
                      {"terminalPolicy", tools ? 1 : 0},
                      {"autoAccountSwitch", 0}};
    if (!before.isEmpty()) {
        // 进程也可能在配置已保存、绑定未提交时退出。只核对，不覆盖既有权限。
        if (!id.isEmpty() && setupSessionId(session->history.value("inputExtensions").toMap()) == id &&
            before == expected) return true;
        return fail(QStringLiteral("已有会话配置，未覆盖执行设置。"));
    }
    session->agent = expected;
    if (!save()) {
        session->agent = before;
        return fail(QStringLiteral("团队执行配置保存失败。"));
    }
    emit changed();
    return true;
}
} // namespace exagent
