#include "team_runtime.h"
#include "runtime_helpers.h"
#include <QFileInfo>

namespace exagent::teams {
using namespace runtime_detail;

QVariantMap TeamRuntime::employeeNotificationContexts() const {
    QVariantMap result = m_host.chat.employeeConversationOwners();
    const auto definitions = QJsonObject::fromVariantMap(m_directory.data());
    QHash<QString, QJsonObject> bindings, assignments;
    for (const auto &v : m_data["bindings"].toArray()) bindings.insert(v.toObject()["id"].toString(), v.toObject());
    for (const auto &v : definitions["assignments"].toArray()) assignments.insert(v.toObject()["id"].toString(), v.toObject());
    // 一次建立会话索引供整个通知列表复用，不为每条通知重复扫描全部执行历史。
    for (const auto &v : m_data["tasks"].toArray()) {
        const auto task = v.toObject(), binding = bindings.value(task["binding"].toString());
        auto member = task["executionSnapshot"].toObject()["member"].toString();
        if (member.isEmpty() && (task["state"] == 0 || task["state"] == 1))
            member = assignments.value(binding["assignment"].toString())["memberId"].toString();
        const auto session = binding["session"].toString();
        if (member.isEmpty() || session.isEmpty()) continue;
        // 通知必须以运行标识匹配冻结身份，不能用同会话后来接手的员工追溯归属。
        result.insert(session + "/" + task["run"].toString(), QVariantMap{{"member", member}, {"project", task["project"].toString()}});
    }
    return result;
}

QVariantList TeamRuntime::employeeConversationContexts(const QString &member, const QString &project) {
    m_directory.reload();
    const auto definitions = QJsonObject::fromVariantMap(m_directory.data());
    QVariantList rows;
    if (!m_directory.error().isEmpty() || find(definitions, "members", member).isEmpty()) return rows;
    for (const auto &value : m_data["bindings"].toArray()) {
        const auto binding = value.toObject();
        if (binding["state"] != 1 || (!project.isEmpty() && binding["project"] != project)) continue;
        const auto assignment = find(definitions, "assignments", binding["assignment"].toString());
        if (assignment["memberId"] != member) continue;
        LocalAssignmentContext valid, readable;
        QString error;
        // 恢复列表与打开入口使用相同授权，撤权后不能继续暴露已保存会话。
        if (!validateBinding(binding, &valid, &error) || valid.execution.memberId != member ||
            !context(binding["assignment"].toString(), binding["grant"].toString(), valid.workspaceId,
                     "conversation.read", &readable, &error)) continue;
        const auto *p = m_host.chat.projects()->catalog.find(binding["project"].toString());
        if (!p) continue;
        const auto *w = m_host.chat.projects()->catalog.workspace(p->id, binding["workspace"].toString());
        rows.append(QVariantMap{{"binding", binding["id"].toString()}, {"project", p->id},
            {"label", p->name + QStringLiteral(" / ") + (w ? QFileInfo(w->path).fileName() : binding["workspace"].toString())},
            {"model", valid.execution.model.modelId}, {"skillCount", valid.execution.skills.size()},
            {"session", m_host.chat.employeeConversation(binding["id"].toString())}});
    }
    return rows;
}

QVariantMap TeamRuntime::openEmployeeConversation(const QString &member, const QString &id) {
    m_error.clear();
    LocalAssignmentContext ctx;
    const auto binding = find(m_data, "bindings", id);
    if (!writable() || !validateBinding(binding, &ctx, &m_error) || ctx.execution.memberId != member) {
        if (m_error.isEmpty()) m_error = QStringLiteral("员工主会话的任职或权限无效。");
        return {{"error", m_error}};
    }
    LocalAssignmentContext readable;
    if (!context(binding["assignment"].toString(), binding["grant"].toString(), ctx.workspaceId,
                 "conversation.read", &readable, &m_error))
        return {{"error", m_error}};
    auto session = m_host.chat.employeeConversation(id);
    const auto settings = m_host.chat.agent()->teamSessionSettings(binding["session"].toString());
    if (session.isEmpty()) {
        const auto definitions = QJsonObject::fromVariantMap(m_directory.data());
        const auto employee = find(definitions, "members", member);
        session = m_host.chat.createTeamConversation(ctx.projectId, ctx.workspaceId,
            QStringLiteral("员工 · %1").arg(employee["name"].toString()).left(120), &m_error);
        // 员工沟通默认只读；项目写入仍走原任务调度及授权，聊天不能隐式扩大工具权限。
        if (session.isEmpty() || !m_host.chat.agent()->setSessionExtension(session, "employee-chat",
                {{"binding", id}, {"member", member}}, &m_error))
            return {{"error", m_error}};
    }
    // 配置失败保留可追踪会话，下次重试复用它，不重复创建空会话。
    if (m_host.chat.agent()->teamSessionSettings(session)["model"].toString().isEmpty() &&
        !m_host.chat.agent()->configureTeamConversation(session, ctx.execution.model.adapter,
            ctx.execution.model.modelId, settings["profile"].toString(), false, false, &m_error))
        return {{"error", m_error}};
    m_host.chat.selectSession(session);
    return {{"session", session}, {"project", ctx.projectId}, {"workspace", ctx.workspaceId}};
}

bool TeamRuntime::employeeInput(const ChatSession &session, int channel, QString &prompt, QString *error) {
    const auto extension = session.history.value("inputExtensions").toMap().value("employee-chat").toMap();
    if (extension.isEmpty()) return true;
    const auto binding = find(m_data, "bindings", extension["binding"].toString());
    LocalAssignmentContext ctx;
    if (channel != AgentController::ChatInput || !validateBinding(binding, &ctx, error) ||
        ctx.execution.memberId != extension["member"].toString() || session.projectId != ctx.projectId ||
        session.workspaceId != ctx.workspaceId) {
        if (error->isEmpty()) *error = QStringLiteral("员工会话身份已变化，请重新选择有效任职。");
        return false;
    }
    LocalAssignmentContext allowed;
    // 继续模型回合会重新读取旧上下文，保留发送授权不能绕过已撤销的读取授权。
    if (!context(binding["assignment"].toString(), binding["grant"].toString(), ctx.workspaceId,
                 "conversation.read", &allowed, error)) return false;
    // 执行任务的授权不能代替员工会话的发送授权；撤销发送权限后下一轮立即拒绝。
    if (!context(binding["assignment"].toString(), binding["grant"].toString(), ctx.workspaceId,
                 "conversation.send", &allowed, error)) return false;
    const auto settings = m_host.chat.agent()->teamSessionSettings(session.id);
    const auto original = m_host.chat.agent()->teamSessionSettings(binding["session"].toString());
    if (settings["write"] != 0 || settings["tools"] != 0 || settings["fullAccess"] != 0 ||
        settings["autoSwitch"] != 0 || settings["adapter"] != ctx.execution.model.adapter ||
        settings["model"] != ctx.execution.model.modelId || settings["profile"] != original["profile"] ||
        settings["executionCwd"] != original["executionCwd"]) {
        *error = QStringLiteral("员工沟通会话的模型或只读权限已变化，已阻止输入。");
        return false;
    }
    const auto definitions = QJsonObject::fromVariantMap(m_directory.data());
    const auto employee = find(definitions, "members", ctx.execution.memberId);
    const auto position = find(definitions, "positions", ctx.execution.positionId);
    prompt = QStringLiteral("你是数字员工 %1，职位 %2。职责：%3。当前项目 %4。\n"
        "这是员工沟通会话，不是任务派发。配置意见仅作为提案，不得声称已修改 Skill、记忆、权限或团队配置。\n\n用户消息\n%5")
        .arg(employee["name"].toString(), position["name"].toString(), position["responsibility"].toString(),
             ctx.projectId, prompt);
    return true;
}
} // namespace exagent::teams
