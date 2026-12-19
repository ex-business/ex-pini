#include "engine.h"
#include "agent/runtime_run.h"
#include "application/agent/history_context.h"
#include <QJsonDocument>

namespace exagent::context {
QString applySandboxHint(QString &prompt, const QVariantMap &configuration,
                         bool planning, bool writable, bool noWorkspace)
{
    // 文件工具的提示只描述已获准的本轮沙箱，配置变更仍需确认。
    if (!configuration.isEmpty()) {
        if (planning) {
            prompt += writable
                ? QStringLiteral("\n本回合允许工作区写入。用户明确要求文件操作时，使用文件工具在当前工作区实际完成并核对。文件操作不等于应用项目配置。")
                : QStringLiteral("\n本回合工作区只读。可以使用工具读取当前目录的文件，禁止修改。");
        } else if (noWorkspace || configuration["kind"].toInt() == 4 || configuration["kind"].toInt() == 1) {
            prompt += QStringLiteral("\n不要调用工具或读取文件。");
        }
    }
    return prompt.size() > PromptLimit ? QStringLiteral("扩展上下文与输入合计超过 64K 字符。") : QString{};
}

bool historyFits(const QJsonArray &messages)
{
    // 沿用适配器实际采用的带缩进 JSON 字节预算，超限在用户消息落盘前拒绝。
    return messages.size() <= HistoryCount && QJsonDocument(messages).toJson().size() <= HistoryBytes;
}

QString prepare(Turn &turn, const ChatSession &session, int account,
                const QString &directory, const QVariantMap &selection)
{
    // 只保留本轮输入，不在重建时累积旧历史、图片或设计选区。
    turn.history = {};
    turn.reference.clear();
    turn.images.clear();
    turn.designElement = {};
    // 服务端线程和本地重放使用同一个权限边界，不允许手选历史绕过撤权。
    if (turn.isolateHistory)
        return selection.isEmpty() ? QString{} : QStringLiteral("项目知识授权已变化，请取消历史引用后再发送。");
    if (account == agent::ModelGateway) {
        // 仅无状态 API 需要重放正文，工具、审批、失败和未完成的输出不作为历史。
        qsizetype characters = 0;
        for (const auto &m : session.messages) {
            if (m.status != MessageStatus::Complete || m.content.isEmpty() ||
                (m.role != MessageRole::User && m.role != MessageRole::Assistant))
                continue;
            characters += m.content.size();
            if (turn.history.size() >= HistoryCount || characters > HistoryBytes)
                return QStringLiteral("模型历史超过上下文上限，请拆分会话；当前消息未派发。");
            turn.history.append(QJsonObject{{"role", m.role == MessageRole::User ? "user" : "assistant"},
                                            {"content", m.content}});
        }
        if (!historyFits(turn.history))
            return QStringLiteral("模型历史超过上下文上限，请拆分会话；当前消息未派发。");
    }
    if (!selection.isEmpty()) {
        // 重新从目标会话读取，避免异步切换后拿当前界面的历史替代目标会话。
        const auto current = historyContext(session, directory, selection["first"].toInt(), selection["last"].toInt());
        if (current != selection || current.contains("error"))
            return QStringLiteral("所选历史已变化，请重新预览。");
        turn.reference = current["text"].toString();
        turn.images = current["images"].toStringList();
    }
    return {};
}

void Turn::attachTo(QJsonObject &request) const
{
    request.insert("prompt", prompt);
    if (request["account"].toInt() == agent::ModelGateway)
        request.insert("history", history);
    if (!reference.isEmpty())
        request.insert("context", reference);
    if (!images.isEmpty())
        request.insert("images", QJsonArray::fromStringList(images));
    if (!designElement.isEmpty())
        request.insert("designElement", designElement);
}
}
