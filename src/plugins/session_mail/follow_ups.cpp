#include "mail.h"
#include "application/agent/agent_controller.h"
#include "agent/runtime_run.h"
#include "plugins/design_mode/design_selection.h"
#include "infrastructure/storage/conversation_image.h"
#include <QUuid>
#include <QFileInfo>
#include <QCryptographicHash>
#include <QJsonDocument>

namespace exagent {
namespace {
constexpr auto Queue = "pendingInstructions";
constexpr auto Inbox = "agentMail";
constexpr int QueueLimit = 12;

QVariantList pendingRows(const ChatSession &s) { return s.history.value(Queue).toList(); }

}

// 固定排队时的项目、权限和模型选择，不复制凭据或动态线程标识。
QVariantMap AgentController::instructionScope(const ChatSession &s, bool withImages) const
{
    QVariantMap values{{"project", s.projectId}, {"session", s.id}, {"workspace", s.workspaceId}};
    for (const auto key : {"account", "accountProfile", "model", "write", "fullAccess", "terminalPolicy"})
        if (s.agent.contains(key)) values.insert(key, s.agent.value(key));
    if (withImages) {
        // 旧版 API 连接可能没有 accountProfile。复用实际路由的账号标识和切号策略，
        // 换号后暂停旧图文，避免把图片送给新账号。纯文字队列仍兼容原有摘要。
        values.insert("imageAccount", accounts::reference(s.agent));
        values.insert("autoAccountSwitch", s.agent.value("autoAccountSwitch").toInt());
    }
    QString directory, error;
    bool write = false;
    const auto extensions = s.history.value("inputExtensions").toMap();
    if (extensions.contains("configuration-chat") &&
        (!planningDirectory || !planningDirectory(s.id, directory, write, &error))) return {};
    if (directory.isEmpty() && !s.workspaceId.isEmpty()) {
        const auto *workspace = m_catalog.workspace(s.projectId, s.workspaceId);
        if (!workspace) return {};
        directory = workspace->path;
    }
    if (!directory.isEmpty()) {
        directory = QFileInfo(directory).canonicalFilePath();
        if (directory.isEmpty()) return {};
    }
    // 只保留授权快照摘要，不能把绑定、目录和扩展的私有字段交给队列展示层。
    values.insert("path", directory);
    values.insert("planningWrite", write);
    values.insert("extensions", extensions);
    const auto bytes = QJsonDocument::fromVariant(values).toJson(QJsonDocument::Compact);
    return {{"binding", QString::fromLatin1(QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex())}};
}

bool AgentController::canQueue() const
{
    const auto *s = find(m_selected);
    const auto run = m_active.constFind(m_selected);
    if (!s || !m_writable || run == m_active.cend() || run->stopping || run->reconciliation
        || !s->history.value("terminalSource").toMap().isEmpty()) return false;
    const auto ext = s->history.value("inputExtensions").toMap();
    return !ext.contains("micro-team") && !ext.contains("human-participation");
}

bool AgentController::editPending(const QString &session, const QString &id)
{
    if (id.isEmpty()) { m_editingInstructions.remove(session); return true; }
    if (session != m_selected || !m_writable) return false;
    for (const auto &item : followUps()) {
        if (item.toMap().value("id") != id) continue;
        m_editingInstructions.insert(session, id);
        return true;
    }
    return false;
}

QVariantList AgentController::followUps() const
{
    const auto *s = find(m_selected);
    if (!s || !m_writable) return {};
    auto rows = pendingRows(*s);
    // 展示层与会话命令只需知道图片数量，不能获取附件路径或存储索引。
    for (auto &value : rows) {
        auto row = value.toMap();
        if (!row.contains("images")) continue;
        row.insert("imageCount", row.take("images").toList().size());
        value = row;
    }
    return rows;
}

QVariantMap AgentController::guidance() const
{
    const auto *s = find(m_selected);
    if (!s || !m_writable) return {};
    const auto records = s->history.value(Inbox).toList();
    for (auto it = records.crbegin(); it != records.crend(); ++it) {
        const auto item = it->toMap();
        if (item.value("from") != s->id || item.value("to") != s->id || item.value("project") != s->projectId)
            continue;
        // 回执跟随原回合，不把旧引导的确认错误地显示在下一轮。
        const auto index = m_latestMarker.value(s->id, -1);
        if (index < 0 || index >= s->messages.size() || s->messages.at(index).id != item.value("run").toString())
            return {};
        return item;
    }
    return {};
}

bool AgentController::canGuide() const
{
    const auto run = m_active.constFind(m_selected);
    if (!m_writable || run == m_active.cend() || run->stopping || run->reconciliation
        || !run->approvals.isEmpty() || run->turn.isEmpty() || !run->mail.isEmpty()
        || m_worker.state() != ipc::ServiceState::Ready) return false;
    // 专属会话的输入插件只支持完整聊天回合，不能用实时邮件绕过它们。
    if (!canQueue() || !find(m_selected)->history.value("inputExtensions").toMap().isEmpty()) return false;
    const int account = run->snapshot.value("account").toInt();
    return account == agent::SystemCodex || account == agent::DedicatedCodex;
}

bool AgentController::appendInstruction(const QString &session, const QString &text, bool guide)
{
    return appendInstructionImpl(session, text, guide, {});
}

bool AgentController::queueImageInstruction(const QString &session, const QString &text, const QVariantList &images)
{
    if (images.isEmpty() || session.isEmpty()) return false;
    if (text.trimmed().startsWith('/') || !approval().isEmpty()) {
        emit failure(QStringLiteral("本地指令或审批不能携带排队图片。"));
        return false;
    }
    return appendInstructionImpl(session, text, false, images);
}

bool AgentController::appendInstructionImpl(const QString &session, const QString &text, bool guide,
                                            const QVariantList &images)
{
    auto *s = find(session);
    const auto run = m_active.constFind(session);
    const auto body = images.isEmpty() ? text.trimmed() : imageMessageText(text);
    if (!s || !canQueue() || session != m_selected || run == m_active.cend() || run->stopping
        || run->reconciliation || s->draft != text || body.isEmpty() || (guide && !canGuide())) return false;
    // 附件、人工参与和选中的历史仅属于普通发送，不能随追加指令投递或被意外清空。
    if (!design::pending(*s).isEmpty() || m_contexts.contains(session) || !inputMessageMetadata(*s).isEmpty()
        || !s->history.value("terminalSource").toMap().isEmpty()) {
        emit failure(QStringLiteral("当前输入有专用上下文，请等待本轮结束后发送。"));
        return false;
    }
    auto records = guide ? s->history.value(Inbox).toList() : pendingRows(*s);
    if (body.size() > mail::MaxText || (!guide && records.size() >= QueueLimit)) {
        emit failure(QStringLiteral("追加指令最多 8192 字，每个会话最多排队 12 条。"));
        return false;
    }
    const auto id = QUuid::createUuid().toString(QUuid::WithoutBraces);
    const auto runId = run->id;
    const auto turn = run->turn;
    QVariantMap row{{"id", id}, {"text", body}, {"run", runId}, {"time", QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs)}};
    QString prompt = body, error;
    if (guide) {
        // 复用现有回合的审批和插件约束，只对当前回合发送一次，不确定时禁止转成排队。
        if ((workspaceAvailable && !workspaceAvailable(*s)) || !applyInputPolicies(*s, MailInput, prompt, &error)
            || prompt.size() > mail::MaxText + 256) {
            emit failure(error.isEmpty() ? QStringLiteral("本轮不能直接引导，请使用排队。") : error);
            return false;
        }
        row.insert("state", mail::Sending);
        row.insert("turn", turn);
        row.insert("project", s->projectId);
        row.insert("from", session);
        row.insert("to", session);
    } else {
        if (!records.isEmpty() && records.first().toMap().value("run") != runId) {
            emit failure(QStringLiteral("上轮队列已暂停，请先处理原队列。"));
            return false;
        }
        const auto binding = instructionScope(*s, !images.isEmpty());
        if (binding.isEmpty()) { emit failure(QStringLiteral("请检查工作区和写入授权。")); return false; }
        row.insert("scope", binding);
        if (!images.isEmpty()) {
            if (!supportsImages(run->snapshot)) {
                emit failure(QStringLiteral("当前模型连接未启用图片能力，未加入队列。"));
                return false;
            }
            QVariantList savedImages;
            QStringList paths;
            const auto error = appendMessageImages(m_repository.sessionDirectory(s->projectId, s->id),
                                                   images, savedImages, paths);
            if (!error.isEmpty()) { emit failure(error); return false; }
            // 队列与草稿清空同次持久化。只保存摘要和展示信息，恢复时重新核对文件与权限。
            for (auto &value : savedImages) {
                auto image = value.toMap();
                image.remove("url");
                value = image;
            }
            row.insert("images", savedImages);
        }
    }
    const auto history = s->history;
    records.append(row);
    s->history.insert(guide ? Inbox : Queue, records);
    s->draft.clear();
    if (!save()) { s->history = history; s->draft = text; return false; }
    if (guide) {
        m_active[session].mail = id;
        const auto request = m_worker.request("agent.steer", {{"conversationId", session}, {"runId", runId},
            {"turnId", turn}, {"mailId", id}, {"text", prompt}});
        if (request.isEmpty()) settleMail(session, runId, id, mail::Unconfirmed);
        else m_mailRequests.insert(request, id);
    }
    emit mailChanged();
    emit saved();
    return true;
}

bool AgentController::changeInstruction(const QString &session, const QString &id, const QString &text, bool withdraw)
{
    auto *s = find(session);
    if (!m_writable || session != m_selected || !s || id.isEmpty()
        || (!withdraw && (text.trimmed().isEmpty() || text.size() > mail::MaxText))) return false;
    const auto before = pendingRows(*s);
    auto rows = before;
    for (int i = 0; i < rows.size(); ++i) {
        auto row = rows.at(i).toMap();
        if (row.value("id") != id) continue;
        // 编辑只替换文字，不能把已绑定图片的追问改成本地命令。撤回始终允许。
        if (!withdraw && row.contains("images") && text.trimmed().startsWith('/')) {
            emit failure(QStringLiteral("带图片的追问不能改为本地命令，请先撤回。"));
            return false;
        }
        if (withdraw) rows.removeAt(i);
        else { row.insert("text", text.trimmed()); rows[i] = row; }
        s->history.insert(Queue, rows);
        if (!save()) { s->history.insert(Queue, before); return false; }
        emit mailChanged();
        return true;
    }
    return false;
}

bool AgentController::resumeInstructions(const QString &session)
{
    return m_writable && session == m_selected && deliverNext(session, {});
}

bool AgentController::deliverNext(const QString &session, const QString &completedRun)
{
    auto *s = find(session);
    if (!s || m_active.contains(session) || !m_repository.writable()) return false;
    const auto rows = pendingRows(*s);
    if (rows.isEmpty()) return false;
    const auto first = rows.first().toMap();
    // 只有原回合成功才能自动推进；应用重启、停止或无关运行结束都不能触发重放。
    if (!completedRun.isEmpty() && first.value("run") != completedRun) return false;
    // 编辑尚未确认时，完成事件不得发出旧文本。
    if (m_editingInstructions.contains(session)) return false;
    const auto binding = instructionScope(*s, first.contains("images"));
    if (binding.isEmpty() || first.value("scope").toMap() != binding || first.value("id").toString().isEmpty()
        || !s->history.value("terminalSource").toMap().isEmpty() || !inputMessageMetadata(*s).isEmpty()) {
        emit failure(QStringLiteral("会话配置或参与状态已变化，队列已暂停，请核对后重新发送。"));
        return false;
    }
    const auto *workspace = m_catalog.workspace(s->projectId, s->workspaceId);
    const auto images = first.value("images").toList();
    if (first.contains("images") && (images.isEmpty() || first.value("text").toString().trimmed().startsWith('/'))) {
        emit failure(QStringLiteral("排队图片缺失或追问包含本地命令，已暂停发送。"));
        return false;
    }
    return submitTo(session, first.value("text").toString(), workspace ? workspace->path : QString{},
                    {}, true, first.value("id").toString(), InputOrigin::Background, images);
}

bool AgentController::consumeNext(ChatSession &s, const QString &id, const QString &run)
{
    auto rows = pendingRows(s);
    if (rows.isEmpty() || rows.first().toMap().value("id") != id) return false;
    const auto binding = instructionScope(s, rows.first().toMap().contains("images"));
    if (binding.isEmpty() || rows.first().toMap().value("scope").toMap() != binding) return false;
    rows.removeFirst();
    for (auto &value : rows) {
        auto row = value.toMap();
        row.insert("run", run);
        value = row;
    }
    s.history.insert(Queue, rows);
    return true;
}
}
