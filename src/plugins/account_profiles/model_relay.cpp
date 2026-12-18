#include "application/chat/chat_controller.h"
#include "account_profiles.h"

namespace exagent {
namespace {
constexpr auto Origin = "relayOrigin";
bool ordinary(const ChatSession &s) {
    // 专属任职、人工参与、终端和导入历史不能脱离原通道的授权与消息策略。
    return s.history.value("inputExtensions").toMap().isEmpty()
        && !s.history.contains("terminalSource") && !s.history.contains("nativeAgent")
        && !s.history.contains("resourceId") && s.projectId != "history.section.examples";
}
QVariantMap rejected(const QString &message) { return {{"error",message}}; }
}

QVariantMap ChatController::relayContext() const {
    if (m_preview || m_current < 0 || !m_storageWritable) return {};
    const auto &s = m_sessions.at(m_current);
    if (!ordinary(s) || !m_projects.catalog.find(s.projectId) ||
        !m_projects.available(s.projectId,s.workspaceId)) return {};
    QVariantMap result{{"session",s.id},{"project",s.projectId},{"workspace",s.workspaceId}};
    const auto parent = s.history.value(Origin).toString();
    if (!parent.isEmpty() && parent != s.id) {
        for (const auto &candidate : m_sessions)
            if (candidate.id == parent && candidate.projectId == s.projectId &&
                candidate.workspaceId == s.workspaceId && ordinary(candidate)) {
                result["origin"] = parent;
                break;
            }
    }
    return result;
}

bool ChatController::returnFromRelay(const QString &session) {
    const auto context = relayContext();
    const auto origin = context.value("origin").toString();
    if (origin.isEmpty() || context.value("session") != session) return false;
    selectSession(origin);
    return currentSessionId() == origin;
}

QVariantMap ChatController::relayModel(const QVariantMap &request, bool confirm) {
    const auto context = relayContext();
    const auto source = request.value("session").toString();
    if (source.isEmpty() || source != context.value("session").toString() ||
        context.value("project") != request.value("project") ||
        context.value("workspace").toString() != request.value("workspace").toString() ||
        m_agent.activeSession(source) || !m_agent.canTransferInput(source))
        return rejected(QStringLiteral("会话已变化或正在执行，请重新打开接力。"));

    if (!confirm && request.value("extract").toBool()) {
        // 本机预览仅摘取本会话已完成的文本。带附件、外部引用或原始隐藏正文的消息一律跳过。
        QVariantMap excerpts;
        const auto &messages = m_sessions.at(m_current).messages;
        for (const auto &message : messages) {
            if (message.status != MessageStatus::Complete || !message.attachments.isEmpty() ||
                !message.files.isEmpty() || !message.originSession.isEmpty() ||
                !message.originalContent.isEmpty() || message.content.isEmpty()) continue;
            if (message.role == MessageRole::User && !excerpts.contains("goal"))
                excerpts["goal"] = message.content.left(240).simplified();
            if (message.role == MessageRole::Assistant)
                excerpts["conclusions"] = message.content.left(240).simplified();
        }
        return {{"fields",excerpts}};
    }

    const auto id = request.value("profile").toString();
    const auto model = request.value("model").toString().trimmed();
    const auto *profiles = qobject_cast<accounts::Profiles *>(m_agent.accountProfiles());
    const auto profile = profiles ? profiles->profile(id) : QJsonObject{};
    const int kind = profile["kind"].toInt();
    if (id.isEmpty() || profile["enabled"] != 1 || model.size() > 128 ||
        model.contains(QChar::Null) || model.contains('\n') || model.contains('\r') ||
        (kind == 7 && profile["acp"].toObject()["readOnlyMode"].toString().trimmed().isEmpty()) ||
        ((kind == 3 || kind == 6) && model.isEmpty()) ||
        (m_agent.account() && id == m_agent.selectedProfile() && model == m_agent.model()))
        return rejected(QStringLiteral("请选择其他可用账号或模型。"));

    // 仅接受预览中主动填写的五个文本字段，不读取旧线程、文件、工具输出及排队指令。
    const auto fields = request.value("fields").toMap();
    const QStringList keys{"goal","constraints","versions","conclusions","gaps"};
    const QStringList labels{QStringLiteral("目标"),QStringLiteral("约束"),QStringLiteral("文件版本"),
                             QStringLiteral("结论"),QStringLiteral("遗漏项")};
    QStringList lines;
    for (int i=0; i<keys.size(); ++i) {
        const auto value = fields.value(keys[i]);
        const auto text = value.toString().trimmed();
        if ((value.isValid() && value.typeId()!=QMetaType::QString) || text.size()>1200 ||
            text.contains(QChar::Null) || (i==0 && text.isEmpty()))
            return rejected(QStringLiteral("请填写接力目标，每项最多 1200 字。"));
        lines << labels[i] + QStringLiteral("：") + (text.isEmpty() ? QStringLiteral("未提供") : text);
    }
    const auto draft = lines.join('\n');
    if (!confirm) return {{"draft",draft},{"session",source}};

    // 只在保存成功后切换。独立会话不继承线程绑定、自动切号、写入、终端或工具授权。
    ChatSession next;
    next.id = createId();
    next.projectId = currentProjectId();
    next.workspaceId = currentWorkspaceId();
    next.title = QStringLiteral("模型接力 · ") + profile["name"].toString();
    next.history.insert(Origin,source);
    next.draft = draft;
    next.agent = {{"accountProfile",id},{"account",kind},{"model",model},
                  {"credentialFile",profile["credentialFile"].toString()},
                  {"autoAccountSwitch",0},{"write",false},{"fullAccess",false},{"terminalPolicy",0}};
    auto sessions = m_sessions;
    sessions.prepend(next);
    auto catalog = m_projects.catalog;
    catalog.selectedSession = next.id;
    catalog.selectedResource.clear();
    QString error;
    if (!m_repository.save(catalog,sessions,&error)) return rejected(error);
    m_sessions = std::move(sessions);
    selectSession(next.id);
    return {{"session",next.id},{"origin",source}};
}
}
