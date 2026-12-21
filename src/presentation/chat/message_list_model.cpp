#include "message_list_model.h"

#include <utility>
#include "presentation/text/markdown_formatter.h"
#include <QRegularExpression>
#include <QJsonDocument>
#include <QJsonObject>
#include <QCryptographicHash>
#include <QTextDocument>
#include <QFutureWatcher>
#include <QTimer>
#include <QUuid>
#include <QThreadPool>
#include <QtConcurrentRun>
#include <QLoggingCategory>
Q_LOGGING_CATEGORY(resourceBlockLog, "exagent.content.resource")

namespace exagent {
namespace {
// 团队派发将指令和运行标记连续写入。仅依据同会话的相邻标记识别，不猜测正文或长度。
bool isInstruction(const QList<ChatMessage> &messages, qsizetype row)
{
    if (messages.at(row).role != MessageRole::User || row + 1 >= messages.size()) return false;
    const auto &marker = messages.at(row + 1);
    return marker.role == MessageRole::Notice && !marker.id.isEmpty()
        && marker.activity.value("serviceId") == "codex-agent"
        && !QUuid(marker.activity.value("teamDispatch").toString()).isNull();
}

// 只折叠与已授权派发相邻的标准成功回执。失败、业务说明和带附件的消息始终可见。
bool foldedReceipt(const QList<ChatMessage> &messages, int row, int first,
                   const QSet<QString> &readable, const QSet<QString> &opened)
{
    const auto &notice = messages.at(row);
    if (notice.role != MessageRole::Notice || row <= first || !isInstruction(messages, row - 1)
        || !readable.contains(notice.id) || opened.contains(messages.at(row - 1).id)
        || notice.status != MessageStatus::Complete || notice.activity.value("taskState").toInt() != 2
        || !notice.title.isEmpty() || !notice.files.isEmpty() || !notice.attachments.isEmpty()
        || notice.activity.contains("human-participation")) return false;
    static const QSet<QString> receipts{QStringLiteral("模型 API 执行完成"), QStringLiteral("执行完成"),
        QStringLiteral("OpenAI API 执行完成"), QStringLiteral("Claude执行完成"), QStringLiteral("Pi执行完成")};
    return receipts.contains(notice.content);
}

// 仅标记回合的流式内容是判定协议。处理时沿用运行提示，完成后再展示摘要，普通聊天照常流式显示。
bool taggedParticipationReply(const QList<ChatMessage> &messages, qsizetype row, const QString &request)
{
    if (request.isEmpty() || messages.at(row).role != MessageRole::Assistant) return false;
    for (auto i = row; i > 0; --i) {
        const auto &previous = messages.at(i - 1);
        if (previous.role == MessageRole::User)
            return previous.activity.value("human-participation").toMap().value("request") == request;
    }
    return false;
}

bool auxiliaryMediaPreview(const ChatMessage &message)
{
    // 与消息呈现的合并规则一致，隐藏的旧辅助首帧不进入跨消息复制结果。
    return message.role == MessageRole::Tool && message.title == QStringLiteral("首帧预览")
        && message.activity.value("sourceKind").toInt() == int(content::BlockSource::Internal)
        && message.activity.value("blockKind").toInt() == int(content::BlockKind::Image)
        && !message.activity.value("taskId").toString().isEmpty();
}
}

MessageListModel::MessageListModel(QObject *parent) : QAbstractListModel(parent), m_fallbackBlocks(this), m_contentStore(&m_fallbackBlocks) {}
void MessageListModel::setContentContext(const QString &conversationId, ContentBlockStore *store)
{
    m_conversationId = conversationId;
    m_contentStore = store ? store : &m_fallbackBlocks;
    m_blocksCache.clear();
}
void MessageListModel::setParticipationRequest(const QString &request)
{
    if (m_participationRequest == request) return;
    // 人工参与只影响展示投影；原始协议仍供执行器判定及整条消息复制。
    m_participationRequest = request;
    m_blocksCache.clear();
    if (count()) emit dataChanged(index(0), index(count() - 1), {BlocksRole});
}

QString MessageListModel::presentationContent(const ChatMessage &message) const
{
    if (m_participationRequest.isEmpty() || message.role != MessageRole::Assistant
            || message.status != MessageStatus::Complete || message.content.size() > 8192) return message.content;
    // 与参与判定协议接受的 JSON 围栏一致，历史原文不做改写。
    auto content = message.content.trimmed();
    if (content.startsWith("```json\n") && content.endsWith("\n```"))
        content = content.mid(8, content.size() - 12);
    const auto doc = QJsonDocument::fromJson(content.toUtf8());
    if (!doc.isObject()) return message.content;
    const auto value = doc.object();
    const QStringList allowed{QStringLiteral("version"), QStringLiteral("request"), QStringLiteral("decision"), QStringLiteral("summary"), QStringLiteral("tasks")};
    for (auto it = value.begin(); it != value.end(); ++it) if (!allowed.contains(it.key())) return message.content;
    const auto decision = value.value("decision");
    const auto summary = value.value("summary");
    if (value.value("version") != 1 || value.value("request") != m_participationRequest
            || !decision.isDouble() || decision.toDouble() != decision.toInt(-1)
            || decision.toInt(-1) < 0 || decision.toInt(-1) > 2
            || !summary.isString() || summary.toString().trimmed().isEmpty() || summary.toString().size() > 4096
            || (value.contains("tasks") && !value.value("tasks").isArray())) return message.content;
    return summary.toString();
}

int MessageListModel::rowCount(const QModelIndex &parent) const { return parent.isValid() ? 0 : m_messages.size() - m_firstLoaded; }
int MessageListModel::count() const { return rowCount(); }
int MessageListModel::totalCount() const { return m_pagedTotal >= 0 ? m_pagedTotal : m_messages.size(); }
bool MessageListModel::hasOlder() const { return m_pagedTotal >= 0 ? count() < m_pagedTotal : m_firstLoaded > 0; }

int MessageListModel::loadOlder()
{
    if (m_pagedTotal >= 0) {
        if (!hasOlder() || !m_olderLoader) return 0;
        if (m_pageBuffer.isEmpty()) { m_pageFailed = false; prefetchOlder(); return 0; }
        auto older = std::move(m_pageBuffer); m_pageBuffer.clear(); --m_nextPage;
        const int added = older.size();
        if (added == 0) return 0;
        beginInsertRows({}, 0, added - 1);
        older.append(m_messages);
        m_messages = std::move(older);
        m_groups.rebuild(m_messages, m_firstLoaded);
        endInsertRows();
        if (added < count()) emit dataChanged(index(added), index(added), {ActivityRole});
        if (count()) emit dataChanged(index(0), index(count() - 1), {GroupRole});
        emit countChanged(); emit paginationChanged();
        return added;
    }
    const int added = qMin(30, m_firstLoaded);
    if (added == 0) return 0;
    // 旧消息按页插入，初次打开只向视图暴露最近 30 条。
    beginInsertRows({}, 0, added - 1);
    m_firstLoaded -= added;
    m_groups.rebuild(m_messages, m_firstLoaded);
    endInsertRows();
    if (added < count()) emit dataChanged(index(added), index(added), {ActivityRole});
    if (count()) emit dataChanged(index(0), index(count() - 1), {GroupRole});
    emit countChanged();
    return added;
}
void MessageListModel::prefetchOlder()
{
    if (m_pagedTotal < 0 || !hasOlder() || !m_olderLoader || m_nextPage < 0 || m_pageFailed || m_loadingPage || !m_pageBuffer.isEmpty() || m_activeReaders >= 2) return;
    static QThreadPool readers;
    readers.setMaxThreadCount(2); readers.setThreadPriority(QThread::LowPriority);
    m_loadingPage = true; ++m_activeReaders; emit paginationChanged();
    const auto generation = m_pageGeneration;
    const auto cancel = m_pageCancel = std::make_shared<std::atomic_bool>(false);
    auto *watcher = new QFutureWatcher<OlderPage>(this);
    connect(watcher, &QFutureWatcher<OlderPage>::finished, this, [this, watcher, generation, cancel] {
        --m_activeReaders;
        if (generation == m_pageGeneration && !cancel->load()) {
            m_loadingPage = false;
            try {
                auto page = watcher->result();
                if (!page.error.isEmpty() || page.messages.isEmpty()) { m_pageFailed = true; emit pageFailure(page.error.isEmpty() ? QStringLiteral("历史页为空，已保留当前内容") : page.error); }
                else { m_pageBuffer = std::move(page.messages); emit olderPageReady(); }
            } catch (...) { m_pageFailed = true; emit pageFailure(QStringLiteral("历史预取失败，已保留当前内容")); }
            emit paginationChanged();
        }
        watcher->deleteLater();
        if (generation != m_pageGeneration && hasOlder()) QTimer::singleShot(0, this, &MessageListModel::prefetchOlder);
    });
    // 文件读取仅捕获无GUI依赖的读取函数与页号；结果按会话代次校验后才交给模型。
    watcher->setFuture(QtConcurrent::run(&readers, [reader = m_olderLoader, page = m_nextPage, cancel] {
        if (cancel->load()) return OlderPage{};
        auto result = reader(page); return cancel->load() ? OlderPage{} : result;
    }));
}
const QList<ChatMessage> &MessageListModel::messages() const { return m_messages; }

QVariant MessageListModel::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() < 0 || index.row() >= rowCount()) return {};
    const auto &message = m_messages.at(m_firstLoaded + index.row());
    switch (role) {
    case GroupRole: return m_groups.info(index.row());
    case IdRole: return message.id;
    case KindRole: return static_cast<int>(message.role);
    case ContentRole: return message.content;
    case TitleRole: return message.title;
    case StatusRole: return static_cast<int>(message.status);
    case ExpandedRole: return message.expanded;
    case ActivityRole: {
        if (message.role == MessageRole::Notice) {
            auto projected = message.activity;
            projected.insert("foldedReceipt", foldedReceipt(m_messages, m_firstLoaded + index.row(),
                                                            m_firstLoaded, m_readableRuns, m_openInstructions));
            return projected;
        }
        if (message.role != MessageRole::User) return message.activity;
        // 仅投影到当前视图，不信任历史数据中的同名字段，也不改写审计记录。
        auto projected = message.activity;
        projected.remove("dispatchRun");
        projected.remove("instructionOpen");
        const int row = m_firstLoaded + index.row();
        if (isInstruction(m_messages, row)) {
            projected.insert("dispatchRun", m_messages.at(row + 1).id);
            projected.insert("instructionOpen", m_openInstructions.contains(message.id));
        }
        return projected;
    }
    case AttachmentsRole: return message.attachments;
    case FilesRole: {
        if (!message.files.isEmpty()) return message.files;
        QVariantList files;
        if (message.role != MessageRole::Tool || message.title != QStringLiteral("文件修改")) return files;
        static const QRegularExpression path("^[^\\n]+\\.(?:qml|cpp|h|mm|md|json|go|js|ts|tsx|jsx|py|txt)$");
        // 兼容早期文本资源：只展示原记录列出的文件，不补造增删行数。
        for (const auto &line : message.content.split('\n')) if (path.match(line.trimmed()).hasMatch()) {
            files.append(QVariantMap{{"path", line.trimmed()}});
            if (files.size() >= 500) break;
        }
        return files;
    }
    case BlocksRole: {
        if (message.role != MessageRole::Assistant && message.role != MessageRole::Notice) return QVariantList{};
        if (const auto *cached = m_blocksCache.object(message.id)) return *cached;
        const bool tagged = taggedParticipationReply(m_messages, m_firstLoaded + index.row(), m_participationRequest);
        if (tagged && message.status == MessageStatus::Running) return QVariantList{};
        const auto presented = tagged ? presentationContent(message)
            : message.expanded ? message.content : m_taskSummaries.value(message.id, message.content);
        auto parsed = MarkdownFormatter().split(presented);
        if (presented != message.content) {
            // 显示与跨消息选区使用同一份块，摘要变化时旧选区按版本失效。
            const auto version = QString::fromLatin1(QCryptographicHash::hash(presented.toUtf8(), QCryptographicHash::Sha256).toHex());
            for (qsizetype i = 0; i < parsed.size(); ++i) {
                auto block = parsed[i].toMap();
                block.insert("blockId", message.id + ".participation." + version + "." + QString::number(i));
                parsed[i] = block;
            }
            m_blocksCache.insert(message.id, new QVariantList(parsed));
            return parsed;
        }
        QString error;
        if (m_contentStore) {
            auto projected = ResourceBlockAdapter(*m_contentStore).project(m_conversationId, message.id, parsed, &error);
            if (error.isEmpty()) parsed = std::move(projected);
            // 超过统一快照预算时仍保留旧渲染原文，不让架构迁移静默丢失历史内容。
            else qCWarning(resourceBlockLog).noquote() << "资源块归约失败，保留原文展示，messageId：" << message.id << "原因：" << error;
        }
        qsizetype bytes = 0;
        for (const auto &entry : parsed) {
            const auto block = entry.toMap();
            bytes += (block.value("text").toString().size() + block.value("html").toString().size()) * 2;
        }
        m_blocksCache.insert(message.id, new QVariantList(parsed), qMax(1, static_cast<int>((bytes + 1023) / 1024)));
        return parsed;
    }
    case TimeRole: return message.createdAt.toLocalTime().toString("HH:mm");
    default: return {};
    }
}

QHash<int, QByteArray> MessageListModel::roleNames() const
{
    return {{IdRole, "messageId"}, {KindRole, "messageKind"}, {ContentRole, "content"},
            {TitleRole, "messageTitle"}, {StatusRole, "messageStatus"}, {ExpandedRole, "expanded"},
            {BlocksRole, "contentBlocks"}, {TimeRole, "timeLabel"}, {FilesRole, "changedFiles"},
            {ActivityRole, "activity"}, {AttachmentsRole, "attachments"}, {GroupRole, "activityGroup"}};
}

QStringList MessageListModel::selectionBlockKeys(int row) const
{
    if (row < 0 || row >= count()) return {};
    const auto &message = m_messages.at(m_firstLoaded + row);
    // 跨行选择必须与可见正文一致，折叠的内部指令不能进入剪贴板。
    if (isInstruction(m_messages, m_firstLoaded + row) && !m_openInstructions.contains(message.id)) return {};
    if (foldedReceipt(m_messages, m_firstLoaded + row, m_firstLoaded, m_readableRuns, m_openInstructions)) return {};
    if (auxiliaryMediaPreview(message) || m_groups.hidden(row)
        || (message.status == MessageStatus::Running
            && taggedParticipationReply(m_messages, m_firstLoaded + row, m_participationRequest))) return {};
    if (message.role == MessageRole::User) return {message.id + ".user"};
    if (message.role == MessageRole::Tool) {
        if (message.title == QStringLiteral("文件修改")) {
            QStringList keys;
            for (const auto &value : data(index(row), FilesRole).toList()) keys.append(message.id + ".file." + value.toMap().value("path").toString());
            return keys;
        }
        QStringList keys;
        if (m_groups.head(row)) keys << message.id + ".group";
        if (!m_groups.collapsed(row)) keys << message.id + ".summary" << message.activity.value("blockId", message.id + ".details").toString();
        return keys;
    }
    QStringList keys;
    for (const auto &value : data(index(row), BlocksRole).toList()) {
        const auto block = value.toMap(); keys.append(block.value("blockId", message.id + ".block." + QString::number(keys.size())).toString());
    }
    return keys;
}

void MessageListModel::setProposalPresentation(const QString &message, bool formatted)
{
    if(m_formattedProposals.contains(message)==formatted)return;
    // 仅改变显示/选区投影，原始内容与块索引保留，完整消息复制仍使用原文。
    if(formatted)m_formattedProposals.insert(message);else m_formattedProposals.remove(message);
    for(int row=0;row<count();++row)if(m_messages.at(m_firstLoaded+row).id==message){emit dataChanged(index(row),index(row),{BlocksRole});break;}
}

QStringList MessageListModel::selectionBlocks(int row) const
{
    if (row < 0 || row >= count()) return {};
    const auto &message = m_messages.at(m_firstLoaded + row);
    // 跨行选择必须与可见正文一致，折叠的内部指令不能进入剪贴板。
    if (isInstruction(m_messages, m_firstLoaded + row) && !m_openInstructions.contains(message.id)) return {};
    if (foldedReceipt(m_messages, m_firstLoaded + row, m_firstLoaded, m_readableRuns, m_openInstructions)) return {};
    if (auxiliaryMediaPreview(message) || m_groups.hidden(row)
        || (message.status == MessageStatus::Running
            && taggedParticipationReply(m_messages, m_firstLoaded + row, m_participationRequest))) return {};
    if (message.role == MessageRole::User) {
        auto text = message.content;
        text.remove(QRegularExpression("[\\r\\n]+$"));
        QTextDocument document;
        document.setHtml(MarkdownFormatter().userPresentation(text, QFont()).value("html").toString());
        return {document.toRawText()};
    }
    if (message.role == MessageRole::Tool) {
        if (message.title == QStringLiteral("文件修改")) {
            QStringList paths;
            for (const auto &entry : data(index(row), FilesRole).toList()) paths.append(entry.toMap().value("path").toString());
            return paths;
        }
        const auto kind = message.activity.value("kind").toInt();
        const auto summary = message.activity.value("summary").toString();
        QStringList blocks;
        if (m_groups.head(row)) blocks << m_groups.info(row).value("summary").toString();
        if (m_groups.collapsed(row)) return blocks;
        blocks << (!summary.isEmpty() ? summary : kind == 3 ? QStringLiteral("已查看 %1 张图像").arg(message.attachments.size())
            : message.title.startsWith(QStringLiteral("运行命令")) && message.status == MessageStatus::Complete ? QStringLiteral("已") + message.title : message.title);
        if (message.expanded && !message.content.isEmpty()) blocks.append(message.content);
        return blocks;
    }
    QStringList result;
    const auto presented = taggedParticipationReply(m_messages, m_firstLoaded + row, m_participationRequest)
        ? presentationContent(message)
        : message.expanded ? message.content : m_taskSummaries.value(message.id, message.content);
    for (const auto &entry : MarkdownFormatter().format(presented, m_dark)) {
        const auto block = entry.toMap();
        if(m_formattedProposals.contains(message.id) && block.value("kind").toInt() == 1 && (block.value("language")=="pini-config" || block.value("language")=="pini-trigger"))result.append(QString{});
        else if (block.value("kind").toInt() == 1) result.append(block.value("text").toString());
        else {
            QTextDocument document;
            document.setHtml(block.value("html").toString());
            result.append(document.toRawText());
        }
    }
    return result;
}

void MessageListModel::replace(QList<ChatMessage> messages)
{
    m_formattedProposals.clear();
    m_openInstructions.clear();
    m_readableRuns.clear();
    m_taskSummaries.clear();
    m_participationRequest.clear();
    ++m_pageGeneration; if (m_pageCancel) m_pageCancel->store(true);
    m_loadingPage = false; m_pageFailed = false; m_pageBuffer.clear();
    beginResetModel();
    m_groups.reset(m_conversationId);
    m_messages = std::move(messages);
    m_pagedTotal = -1;
    m_olderLoader = {};
    m_firstLoaded = qMax(0, static_cast<int>(m_messages.size()) - 30);
    m_blocksCache.clear();
    m_groups.rebuild(m_messages, m_firstLoaded);
    endResetModel();
    emit countChanged();
}

void MessageListModel::replacePaged(QList<ChatMessage> latest, int total, int nextPage, std::function<OlderPage(int)> olderLoader)
{
    // 资源模式只保留已读取页和最多一个预取页，不在主线程读取历史文件。
    m_formattedProposals.clear();
    m_openInstructions.clear();
    m_readableRuns.clear();
    m_taskSummaries.clear();
    m_participationRequest.clear();
    ++m_pageGeneration; if (m_pageCancel) m_pageCancel->store(true);
    m_loadingPage = false; m_pageFailed = false; m_pageBuffer.clear(); m_nextPage = nextPage;
    beginResetModel();
    m_groups.reset(m_conversationId);
    m_messages = std::move(latest);
    m_firstLoaded = 0;
    m_pagedTotal = total;
    m_olderLoader = std::move(olderLoader);
    m_blocksCache.clear();
    m_groups.rebuild(m_messages, m_firstLoaded);
    endResetModel();
    emit countChanged();
}

void MessageListModel::append(ChatMessage message)
{
    const auto row = rowCount();
    // 只有工具行可以加入末尾分组。追加指令、状态或回复不应触发整列的布局更新，
    // 未分组的尾行由 info() 返回空，后续工具行或历史分页仍会重建。
    const bool affectsGroups = message.role == MessageRole::Tool;
    beginInsertRows({}, row, row);
    m_messages.append(std::move(message));
    if (affectsGroups) m_groups.rebuild(m_messages, m_firstLoaded);
    endInsertRows();
    if (row > 0 && isInstruction(m_messages, m_firstLoaded + row - 1))
        emit dataChanged(index(row - 1), index(row - 1), {ActivityRole});
    if (affectsGroups && count()) emit dataChanged(index(0), index(count() - 1), {GroupRole});
    emit countChanged();
    emit contentUpdated();
}

void MessageListModel::upsertServiceMessage(ChatMessage message)
{
    for (int row = 0; row < m_messages.size(); ++row) {
        if (m_messages[row].id != message.id) continue;
        // 后台更新不重置展开状态和整份列表，避免打断阅读、滚动和文字选择。
        const auto &previousMessage = m_messages.at(row);
        const bool assistant = previousMessage.role == MessageRole::Assistant && message.role == MessageRole::Assistant;
        // 普通状态回执不参与工具分组。角色跨越工具边界时必须重算原有组。
        const bool touchesTools = previousMessage.role == MessageRole::Tool || message.role == MessageRole::Tool;
        const bool groupChanged = touchesTools && (message.status != previousMessage.status || message.title != previousMessage.title
            || message.activity.value("kind") != previousMessage.activity.value("kind")
            || !ActivityGroupProjection::sameGroup(message, previousMessage));
        // 完成回执通常仍共享原正文，只需通知状态与活动。人工参与的显示取决于完成状态，
        // 有摘要或正文发生分离时也必须照常失效，避免旧版内容覆盖新结果。
        const bool keepBody = assistant && m_participationRequest.isEmpty() && !m_taskSummaries.contains(message.id)
            && previousMessage.content.size() == message.content.size()
            && previousMessage.content.constData() == message.content.constData();
        const bool wasInstruction = row > m_firstLoaded && isInstruction(m_messages, row - 1);
        message.expanded = m_messages[row].expanded;
        m_messages[row] = std::move(message);
        if (!keepBody) m_blocksCache.remove(m_messages.at(row).id);
        if (row >= m_firstLoaded) {
            const auto current = index(row - m_firstLoaded);
            if (keepBody) emit dataChanged(current, current, {TitleRole, StatusRole, ActivityRole});
            else emit dataChanged(current, current, {ContentRole, TitleRole, StatusRole, ActivityRole, BlocksRole});
        }
        if (row > m_firstLoaded && wasInstruction != isInstruction(m_messages, row - 1)) {
            m_openInstructions.remove(m_messages.at(row - 1).id);
            const auto previous = index(row - m_firstLoaded - 1);
            emit dataChanged(previous, previous, {ActivityRole});
        }
        if (groupChanged) refreshGroups();
        emit contentUpdated(); return;
    }
    append(std::move(message));
}

void MessageListModel::appendText(const QString &messageId, const QString &delta)
{
    for (int row = 0; row < m_messages.size(); ++row) {
        if (m_messages[row].id != messageId) continue;
        // 流式内容仅通知当前消息，避免重新创建整段历史的 delegate。
        m_messages[row].content.append(delta);
        m_blocksCache.remove(messageId);
        const int visibleRow = row - m_firstLoaded;
        if (visibleRow >= 0) emit dataChanged(index(visibleRow), index(visibleRow), {ContentRole, BlocksRole});
        emit contentUpdated();
        return;
    }
}

void MessageListModel::setTeamPresentation(const QString &session, const QSet<QString> &runs,
                                           const QHash<QString, QString> &summaries)
{
    if (session != m_conversationId || (runs == m_readableRuns && summaries == m_taskSummaries)) return;
    const auto oldRuns = m_readableRuns;
    m_readableRuns = runs;
    const auto previous = m_taskSummaries;
    m_taskSummaries = summaries;
    if (m_openInstructions.isEmpty() && previous == summaries && oldRuns == runs) return;
    // 授权或摘要变化时只更新对应消息，选区按块身份失效，保留其他消息的阅读位置。
    for (int row = m_firstLoaded; row < m_messages.size(); ++row) {
        const auto &message = m_messages.at(row);
        const auto item = index(row - m_firstLoaded);
        if (previous.value(message.id) != summaries.value(message.id)) {
            m_blocksCache.remove(message.id);
            emit dataChanged(item, item, {BlocksRole});
        }
        // 权限变化后同步刷新回执，避免指令不可展开时仍隐藏成功状态。
        if (message.role == MessageRole::Notice && oldRuns.contains(message.id) != runs.contains(message.id))
            emit dataChanged(item, item, {ActivityRole});
        if (!m_openInstructions.contains(message.id)) continue;
        if (isInstruction(m_messages, row) && runs.contains(m_messages.at(row + 1).id)) continue;
        m_openInstructions.remove(message.id);
        emit dataChanged(item, item, {ActivityRole});
    }
}

void MessageListModel::toggleInstruction(int row, const QString &messageId)
{
    // 分页和快速切换会复用行，展开前同时校验行号与消息身份。
    if (row < 0 || row >= rowCount() || m_messages.at(m_firstLoaded + row).id != messageId
        || !isInstruction(m_messages, m_firstLoaded + row)
        || !m_readableRuns.contains(m_messages.at(m_firstLoaded + row + 1).id)) return;
    if (!m_openInstructions.remove(messageId)) m_openInstructions.insert(messageId);
    emit dataChanged(index(row), index(row + 1), {ActivityRole});
    emit presentationChanged();
}

void MessageListModel::toggleExpanded(int row)
{
    if (row < 0 || row >= rowCount()) return;
    auto &message = m_messages[m_firstLoaded + row];
    message.expanded = !message.expanded;
    if (m_taskSummaries.contains(message.id)) {
        m_blocksCache.remove(message.id);
        emit dataChanged(index(row), index(row), {ExpandedRole, BlocksRole});
    } else {
        emit dataChanged(index(row), index(row), {ExpandedRole});
    }
    emit presentationChanged();
}

void MessageListModel::refreshGroups()
{
    m_groups.rebuild(m_messages, m_firstLoaded);
    if (count()) emit dataChanged(index(0), index(count() - 1), {GroupRole});
}
void MessageListModel::revealActivity(int row)
{
    // 精确定位先展开目标所在组，保留原消息 ID 和选择顺序。
    if (m_groups.hidden(row)) toggleActivityGroup(row);
}
void MessageListModel::toggleActivityGroup(int row)
{
    const auto group = m_groups.info(row);
    if (!m_groups.toggle(row)) return;
    emit dataChanged(index(group.value("first").toInt()), index(group.value("last").toInt()), {GroupRole});
    emit presentationChanged();
}

void MessageListModel::setDark(bool dark)
{
    if (m_dark == dark) return;
    m_dark = dark;
    m_blocksCache.clear();
    if (count() > 0) emit dataChanged(index(0), index(count() - 1), {BlocksRole});
}

} // namespace exagent
