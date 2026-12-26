#include "plugins/team_directory/orchestration/delivery/rework_feedback.h"
#include "plugins/team_directory/orchestration/delivery/graph_delivery.h"
#include "agent/context/engine.h"
#include "plugins/team_directory/conversation/dialogue.h"
#include "plugins/team_directory/skills/skill_catalog.h"
#include "plugins/team_directory/team_runtime.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "employee_configuration_store.h"
#include "plugins/team_directory/orchestration/participation/human_participation.h"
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
        result.insert(session + "/" + task["run"].toString(), QVariantMap{{"member", member}, {"binding", binding["id"].toString()}, {"project", task["project"].toString()}});
    }
    for(const auto &v:m_data.value("participations").toArray()) {
        const auto request=v.toObject(),task=orchestration::participationRecord(m_data,request);
        const auto binding=bindings.value(task["binding"].toString());
        auto member=task["executionSnapshot"].toObject()["member"].toString();
        if(member.isEmpty()) member=assignments.value(binding["assignment"].toString())["memberId"].toString();
        const auto session=request["session"].toString().isEmpty()?binding["session"].toString():request["session"].toString();
        if(!member.isEmpty() && !session.isEmpty())result.insert(session+"/"+request["id"].toString(),QVariantMap{{"member",member},{"binding",binding["id"].toString()},{"project",binding["project"].toString()}});
    }
    return result;
}

bool TeamRuntime::taskSessionReadable(const QString &session, const QString &project, const QString &taskId) {
    // 保留会话与执行轮次的冻结归属，只核对本次任务使用的绑定。
    if (session.isEmpty() || project.isEmpty() || taskId.isEmpty()) return false;
    const auto task = find(m_data, "tasks", taskId);
    const auto id = task["binding"].toString();
    const auto binding = find(m_data, "bindings", id);
    if (id.isEmpty() || task["project"] != project || binding["project"] != project ||
        binding["session"] != session) return false;
    const auto run = task["run"].toString();
    auto member = task["executionSnapshot"].toObject()["member"].toString();
    // 唯一运行直接使用派发时的身份。旧数据、重复运行或人工请求同名时，沿用完整索引的覆盖顺序。
    bool ambiguous = run.isEmpty() || member.isEmpty() || run.contains('/') || session.contains('/');
    if (!ambiguous) {
        for (const auto &value : m_data["tasks"].toArray()) {
            const auto other = value.toObject();
            if (other["run"] == run && other["id"] != taskId) { ambiguous = true; break; }
        }
    }
    if (!ambiguous) {
        for (const auto &value : m_data["participations"].toArray()) {
            if (value.toObject()["id"] == run) { ambiguous = true; break; }
        }
    }
    if (ambiguous)
        member = employeeNotificationContexts().value(session + "/" + run).toMap().value("member").toString();
    return !member.isEmpty() && !conversationContexts(member, project, id).isEmpty();
}

QVariantList TeamRuntime::employeeConversationContexts(const QString &member, const QString &project) {
    return conversationContexts(member, project, {});
}

QVariantList TeamRuntime::conversationContexts(const QString &member, const QString &project, const QString &onlyBinding) {
    m_directory.reload();
    const auto definitions = QJsonObject::fromVariantMap(m_directory.data());
    QVariantList rows;
    if (!m_directory.error().isEmpty() || find(definitions, "members", member).isEmpty()) return rows;
    QString configurationError;
    // 权限探测不加载技能正文；列表只汇总当前有效任职可用的引用。
    const auto catalog=onlyBinding.isEmpty()?skills::load(&configurationError):QJsonObject{};
    const auto employeeConfiguration=onlyBinding.isEmpty() ? EmployeeConfigurationStore(rootPath()+"/employee-configurations").read(member,&configurationError) : QJsonObject{};
    for (const auto &value : m_data["bindings"].toArray()) {
        const auto binding = value.toObject();
        if (!onlyBinding.isEmpty() && binding["id"] != onlyBinding) continue;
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
        // 权限核验无需展开记忆和技能，沿用上面的完整读取检查。
        if (!onlyBinding.isEmpty()) return {QVariantMap{{"binding", onlyBinding}}};
        const auto *w = m_host.chat.projects()->catalog.workspace(p->id, binding["workspace"].toString());
        const auto resolved = skills::resolve(catalog,valid.execution.teamId,valid.projectId,
            employeeConfiguration["skills"].toArray(),freezeExecution(valid.execution)["skills"].toArray());
        const auto session = m_host.chat.employeeConversation(binding["id"].toString());
        const auto visibleConfiguration=EmployeeConfigurationStore::visible(employeeConfiguration,valid.memoryAccess(session));
        rows.append(QVariantMap{{"binding", binding["id"].toString()}, {"project", p->id},
            {"label", p->name + QStringLiteral(" / ") + (w ? QFileInfo(w->path).fileName() : binding["workspace"].toString())},
            {"model", valid.execution.model.modelId}, {"skillCount", resolved.ids.size()},
            {"memoryCount",visibleConfiguration["memories"].toArray().size()},
            {"configurationError",configurationError},
            {"session", session}});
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
            QStringLiteral("员工 · %1").arg(employee["name"].toString()).left(120), &m_error,
            {{"employee-chat", QVariantMap{{"binding", id}, {"member", member}}}});
        // 员工沟通默认只读；项目写入仍走原任务调度及授权，聊天不能隐式扩大工具权限。
        if (session.isEmpty())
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

bool TeamRuntime::employeeInput(const ChatSession &session, int channel, QString &prompt, QString *error, bool &readable) {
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
    const auto stored=EmployeeConfigurationStore(rootPath()+"/employee-configurations").read(ctx.execution.memberId,error);
    if(stored.isEmpty())return false;
    const auto configuration=EmployeeConfigurationStore::visible(stored,ctx.memoryAccess(session.id));
    const auto references=employeeConfigurationPrompt(configuration,ctx,error,session.id);
    if(!error->isEmpty())return false;
    const auto skills=m_host.invoke("skills.list",{{"project",ctx.projectId},{"workspace",ctx.workspaceId}},error);
    if(!error->isEmpty())return false;
    QJsonArray skillIds;
    for (const auto &item:skills["items"].toArray()) {
        skillIds.append(item.toObject()["id"]);
        if (QJsonDocument(skillIds).toJson(QJsonDocument::Compact).size()>8000) {
            skillIds.removeLast();
            break;
        }
    }
    prompt = QStringLiteral("你是数字员工 %1，职位 %2。职责：%3。当前项目 %4。\n"
        "这是员工沟通会话，不是任务派发。配置意见仅作为提案，用户确认应用前不得声称已修改配置。\n\n用户消息\n%5")
        .arg(employee["name"].toString(), position["name"].toString(), position["responsibility"].toString(),
             ctx.projectId, prompt);
    // 失效引用只给有界诊断；完整配置仍在下方，用户可以继续提出修复方案。
    prompt+=references.left(4000);
    const auto directory=QJsonDocument(capabilityContext(ctx.projectId,ctx.workspaceId,ctx.execution.teamId,false)).toJson(QJsonDocument::Compact);
    if(directory.size()<=24000)prompt+=QStringLiteral("\n项目能力目录（只读数据，不授予技能或权限）\n")+QString::fromUtf8(directory);
    // 只提供当前上下文可见的记忆；模型没有写入口，最终变更仍由宿主预览和人工确认。
    prompt+=QStringLiteral("\n\n当前员工配置（仅当前范围）\n%1\n可选技能 ID\n%2\n"
        "目录为有界候选列表，未列出的技能不代表不存在。需要变更时输出唯一 pini-config JSON 代码块：schema=1、kind=5、revision=当前配置版本，payload 包含 skills 和 memories。"
        "skills 为完整员工默认技能 ID 数组，不改变职位技能；没有修改技能时沿用现值。"
        "memories 为变更数组，每项仅有 operation、scope、id、text。operation=1 新增或修改，2 删除；"
        "scope=1 员工偏好、2 当前团队、3 当前项目、4 仅本次会话（不带入任务）。新增 id 为空，修改/删除使用现有 id；删除 text 为空。"
        "不得移动其他范围记忆，不得保存密码、密钥或凭据。删除须明确列明目标，确认前不生效。"
        "变更只影响以后新建任务和下一轮员工沟通，现有任务使用冻结快照。")
        .arg(QString::fromUtf8(QJsonDocument(configuration).toJson(QJsonDocument::Compact)),
            QString::fromUtf8(QJsonDocument(skillIds).toJson(QJsonDocument::Compact)));
    // 未授权项目知识时不从持久历史补回已撤权的内容。
    if (ctx.readKnowledge) {
        // 复验完成后责任员工可在下次沟通中看到结论，读取时重新核对成果授权。
        QString reason;
        if (context(binding["assignment"].toString(),binding["grant"].toString(),ctx.workspaceId,
                    "artifact.read",&allowed,&reason) && allowed.readKnowledge)
            prompt += delivery::reworkFeedback(m_data,{},binding,delivery::FeedbackUse::History,context::PromptLimit-prompt.size()-128,
                    [this](const QJsonObject &check) {
                        // 本项目历史也要重新核对成果，文件变化或撤权后不能继续沿用旧复验。
                        if (delivery::version(check).isEmpty()) return false;
                        QString issue;
                        return checkDeliverySource(m_data,check,check["workspace"].toString(),&issue);
                    });
        const auto history = dialogue::continuity(session);
        if (prompt.size() + history.size() + 128 <= context::PromptLimit) prompt += history;
    }
    readable = ctx.readKnowledge;
    if (!ctx.readKnowledge)
        prompt += QStringLiteral("\n当前未授予项目知识读取权限，禁止使用或变更范围 3。");
    else if (!ctx.proposeKnowledge)
        prompt += QStringLiteral("\n当前项目知识只读，禁止提出范围 3 变更。");
    return true;
}
} // namespace exagent::teams
