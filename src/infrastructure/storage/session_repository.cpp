#include "session_repository.h"
#include "conversation_image.h"
#include "session_snapshot_file.h"
#ifdef Q_OS_MACOS
#include "session_snapshot_reader.h"
#include <QtConcurrentRun>
#endif
#include <QUrl>

#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QThreadPool>
#include <QtConcurrentMap>
#include <memory>
#include <utility>

namespace exagent {

SessionRepository::SessionRepository(QString directory, QString filename)
    : m_directory(std::move(directory)), m_filename(std::move(filename)) {}

QString SessionRepository::filePath() const { return QDir(m_directory).filePath(m_filename); }

QList<ChatSession> SessionRepository::load(QString *error) const
{
    QFile file(filePath());
    if (!file.exists()) return {};
    if (!file.open(QIODevice::ReadOnly)) {
        *error = QStringLiteral("无法读取本地会话：%1").arg(file.errorString());
        return {};
    }
    QJsonParseError parseError;
    const auto document = QJsonDocument::fromJson(file.readAll(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()
        || document.object().value("schemaVersion").toInt(-1) != 1
        || !document.object().value("sessions").isArray()) {
        // 读取失败时由控制器禁止写回，保留原文件供恢复，不覆盖已有数据。
        *error = QStringLiteral("本地会话格式无法识别，已保留原文件并暂停保存。");
        return {};
    }
    QList<ChatSession> sessions;
    for (const auto &value : document.object().value("sessions").toArray()) {
        const auto object = value.toObject();
        ChatSession session;
        session.id = object.value("id").toString();
        session.title = object.value("title").toString();
        session.agent = object.value("agent").toObject().toVariantMap();
        session.history = object.value("history").toObject().toVariantMap();
        session.transfers = object.value("transfers").toArray().toVariantList();
        session.draft = object.value("draft").toString();
        session.updatedAt = QDateTime::fromString(object.value("updatedAt").toString(), Qt::ISODateWithMs);
        if (session.id.isEmpty() || !object.value("messages").isArray()) {
            *error = QStringLiteral("会话记录不完整，已暂停写回以保护已有内容。");
            return {};
        }
        for (const auto &entry : object.value("messages").toArray()) {
            const auto messageObject = entry.toObject();
            const int role = messageObject.value("role").toInt(-1);
            const int status = messageObject.value("status").toInt(-1);
            if (role < 1 || role > 4 || status < 0 || status > 3
                || messageObject.value("id").toString().isEmpty()) {
                *error = QStringLiteral("消息包含未知状态，已暂停写回并保留原文件。");
                return {};
            }
            ChatMessage message;
            message.startsTurn = messageObject.value("startsTurn").toBool(false);
            message.originSession = messageObject.value("originSession").toString();
            message.originMessage = messageObject.value("originMessage").toString();
            message.id = messageObject.value("id").toString();
            message.role = static_cast<MessageRole>(role);
            message.status = static_cast<MessageStatus>(status);
            message.originalContent = messageObject.value("originalContent").toString();
            message.content = messageObject.value("content").toString();
            message.title = messageObject.value("title").toString();
            message.files = messageObject.value("files").toArray().toVariantList();
            message.activity = messageObject.value("activity").toObject().toVariantMap();
            message.attachments = messageObject.value("attachments").toArray().toVariantList();
            for (auto &value : message.attachments) {
                auto attachment = value.toMap();
                if (!attachment.contains("asset")) continue;
                const auto path = conversationImagePath(m_directory, attachment.value("asset").toString());
                if (path.isEmpty()) { *error = QStringLiteral("会话图片索引不合法。"); return {}; }
                attachment.insert("url", QUrl::fromLocalFile(path).toString());
                value = attachment;
            }
            message.expanded = messageObject.value("expanded").toBool();
            message.readTimestamp(messageObject.value("createdAt").toString());
            session.messages.append(message);
        }
        sessions.append(session);
    }
    return sessions;
}

namespace {
// 大会话每次派发、收取回执和完成时都必须落盘。正文很少改变，
// 单独复用其 JSON 字符串，避免为每个状态更新重新构造整棵消息树。
constexpr qsizetype MinCachedCharacters = 16 * 1024;
constexpr qsizetype MaxCachedBytes = 128 * 1024 * 1024;
constexpr qsizetype BatchCharacters = 4 * 1024 * 1024;
constexpr qsizetype ParallelThreshold = 1024 * 1024;
constexpr qsizetype MaxPrefixRows = 16384;
constexpr qsizetype MaxFieldBytes = 8 * 1024 * 1024;
constexpr auto HistoryStart = "{\"schemaVersion\":1,\"sessions\":[";
constexpr auto MessageStart = "{\"messages\":[";
constexpr auto BodyStart = ",\"content\":";

bool sameBody(const QString &saved, const QString &current)
{
    // 两份快照持有不可变的共享字符串。相同长度且仍共享存储时无需将上百兆旧正文换入内存。
    // 一旦编辑或重新载入导致分离，仍比较完整内容，不能只认消息 ID 或摘要。
    return saved.size() == current.size() && (saved.constData() == current.constData() || saved == current);
}

QJsonObject messageFields(const ChatMessage &message)
{
    auto attachments = message.attachments;
    for (auto &value : attachments) {
        auto attachment = value.toMap();
        if (attachment.contains("asset")) { attachment.remove("url"); value = attachment; }
    }
    QJsonObject entry{
        {"id", message.id}, {"startsTurn", message.startsTurn}, {"originSession", message.originSession},
        {"originMessage", message.originMessage}, {"role", static_cast<int>(message.role)},
        {"status", static_cast<int>(message.status)}, {"title", message.title}, {"expanded", message.expanded},
        {"files", QJsonArray::fromVariantList(message.files)}, {"activity", QJsonObject::fromVariantMap(message.activity)},
        {"attachments", QJsonArray::fromVariantList(attachments)}, {"createdAt", message.timestamp()}};
    if (!message.originalContent.isNull()) entry.insert("originalContent", message.originalContent);
    return entry;
}

class SessionWriter {
public:
    SessionWriter(SessionSnapshotFile &file, SessionBodyCache *cache) : m_file(file), m_cache(cache) {}

    bool write(const ChatSession &session)
    {
        QJsonObject record{{"id", session.id}, {"title", session.title}, {"draft", session.draft},
            {"transfers", QJsonArray::fromVariantList(session.transfers)},
            {"updatedAt", session.updatedAt.toString(Qt::ISODateWithMs)}};
        if (!session.agent.isEmpty()) record.insert("agent", QJsonObject::fromVariantMap(session.agent));
        if (!session.history.isEmpty()) record.insert("history", QJsonObject::fromVariantMap(session.history));
        m_next.sessionId = session.id;
        // 易变化的标题、草稿和运行信息放在数组之后，避免挪动全部历史正文的字节位置。
        if (!append(MessageStart)) return false;
        qsizetype index = 0;
        if (m_file.cloned()) {
            // 正文与其他字段须分别完全一致。遇到第一处差异，后面所有消息都重新写入。
            const auto &previous = m_cache->snapshot->rows;
            while (index < previous.size() && index < session.messages.size()) {
                const auto &old = previous.at(index);
                const auto &message = session.messages.at(index);
                if (!sameBody(old.text, message.content) || old.fields != fields(message)) break;
                m_prefix.rows.append(old);
                m_fieldBytes += old.fields.size();
                ++index;
            }
            if (index && !m_file.seek(m_prefix.rows.constLast().end)) return false;
        }
        while (index < session.messages.size())
            if (!writeBatch(session.messages, index)) return false;
        auto tail = QJsonDocument(record).toJson(QJsonDocument::Compact);
        return tail.size() >= 3 && tail.startsWith('{') && append("],") && append(QByteArrayView(tail).sliced(1));
    }

    bool append(QByteArrayView bytes) { return m_file.append(bytes); }

    void publish()
    {
        if (!m_cache) return;
        if (!m_prefix.rows.isEmpty() && m_file.remember(m_prefix))
            m_next.snapshot = std::make_shared<SessionSnapshot>(std::move(m_prefix));
        if (m_next.snapshot || !m_next.entries.isEmpty() || m_cache->sessionId == m_next.sessionId)
            *m_cache = std::move(m_next);
    }

    static QByteArray fields(const ChatMessage &message)
    {
        // 仅拼接固定结构分隔符。所有动态值交给 Qt 编码，保持原 schema 和转义规则。
        auto bytes = QJsonDocument(messageFields(message)).toJson(QJsonDocument::Compact);
        if (bytes.size() < 3 || !bytes.endsWith('}')) return {};
        bytes.chop(1);
        return bytes;
    }

private:
    struct Body { const ChatMessage *message; QByteArray json; };

    QByteArray cachedBody(const ChatMessage &message) const
    {
        if (!m_cache || message.content.size() < MinCachedCharacters || m_cache->sessionId != m_next.sessionId)
            return {};
        const auto it = m_cache->entries.constFind(message.id);
        // 同一条回复在流式追加或被编辑时 ID 不变，必须确认完整原文也相同。
        if (it != m_cache->entries.cend() && sameBody(it->text, message.content)) return it->json;
        return {};
    }

    bool writeBatch(const QList<ChatMessage> &messages, qsizetype &index)
    {
        QList<Body> batch;
        qsizetype pending = 0;
        while (index + batch.size() < messages.size() && batch.size() < 128) {
            const auto &message = messages.at(index + batch.size());
            auto json = cachedBody(message);
            const auto size = json.isEmpty() ? message.content.size() : 0;
            if (!batch.isEmpty() && size > BatchCharacters - pending) break;
            pending += size;
            batch.append({&message, std::move(json)});
        }
        // 冷启动后只并行编码不可变的原文。独立线程池不占用代理与索引任务队列，
        // 每批完成后由调用方按原顺序落盘，不能提前向发送方确认保存成功。
        const auto encode = [](Body &body) {
            if (!body.json.isEmpty()) return;
            body.json = QJsonValue(body.message->content).toJson(QJsonValue::JsonFormat::Compact);
            if (body.message->content.size() >= MinCachedCharacters) body.json.squeeze();
        };
        if (pending >= ParallelThreshold && batch.size() > 1) {
            if (!m_encoders) {
                m_encoders = std::make_unique<QThreadPool>();
                m_encoders->setMaxThreadCount(3);
            }
            QtConcurrent::blockingMap(m_encoders.get(), batch, encode);
        } else {
            for (auto &body : batch) encode(body);
        }
        for (const auto &body : std::as_const(batch)) {
            const auto &message = *body.message;
            const auto metadata = fields(message);
            if (body.json.isEmpty() || metadata.isEmpty() || (index != 0 && !append(",")) || !append(metadata)
                || !append(BodyStart) || !append(body.json) || !append("}")) return false;
#ifdef Q_OS_MACOS
            // 只记住连续前缀，限制行数和元数据体积。正文采用 QString 共享，不另复制。
            if (m_cache && index == m_prefix.rows.size() && index < MaxPrefixRows
                && metadata.size() <= MaxFieldBytes - m_fieldBytes && m_file.position() > 0) {
                m_prefix.rows.append({message.content, metadata, m_file.position()});
                m_fieldBytes += metadata.size();
            }
#endif
            if (m_cache && !m_file.cloned() && message.content.size() >= MinCachedCharacters
                && body.json.size() <= MaxCachedBytes - m_bytes) {
                m_next.entries.insert(message.id, {message.content, body.json});
                m_bytes += body.json.size();
            }
            ++index;
        }
        return true;
    }

    SessionSnapshotFile &m_file;
    SessionBodyCache *m_cache;
    SessionBodyCache m_next;
    SessionSnapshot m_prefix;
    qsizetype m_fieldBytes = 0;
    std::unique_ptr<QThreadPool> m_encoders;
    qsizetype m_bytes = 0;
};
} // namespace

#ifdef Q_OS_MACOS
void SessionBodyCache::prepare(const QString &path, const ChatSession &session)
{
    if (session.messages.isEmpty() || QFileInfo(path).size() < 4 * 1024 * 1024) return;
    sessionId = session.id;
    // 只持有不可变副本，不捕获仓库或控制器。若首次发送早于预热完成，直接完整保存。
    preparing = QtConcurrent::run([path, messages = session.messages]() -> std::shared_ptr<const SessionSnapshot> {
        auto prefix = std::make_shared<SessionSnapshot>();
        SessionSnapshotReader source;
        if (!source.open(path, *prefix) || !source.consume(HistoryStart) || !source.consume(MessageStart)) return {};
        qsizetype remaining = MaxFieldBytes;
        for (const auto &message : messages) {
            if (prefix->rows.size() >= MaxPrefixRows || message.content.size() > BatchCharacters) break;
            const auto metadata = SessionWriter::fields(message);
            if (metadata.isEmpty() || metadata.size() > remaining) break;
            if ((!prefix->rows.isEmpty() && !source.consume(",")) || !source.consume(metadata)
                || !source.consume(BodyStart)) return {};
            const auto json = QJsonValue(message.content).toJson(QJsonValue::JsonFormat::Compact);
            if (json.isEmpty() || !source.consume(json) || !source.consume("}") || source.position() <= 0) return {};
            prefix->rows.append({message.content, metadata, source.position()});
            remaining -= metadata.size();
        }
        if (prefix->rows.isEmpty() || !source.unchanged(*prefix)) return {};
        return prefix;
    });
}
#endif

bool SessionRepository::save(const QList<ChatSession> &sessions, QString *error, SessionBodyCache *cache) const
{
    if (!QDir().mkpath(m_directory)) {
        *error = QStringLiteral("无法创建本地会话目录。");
        return false;
    }
    SessionSnapshotFile file(filePath());
    const bool sameSession = cache && sessions.size() == 1 && sessions.first().id == cache->sessionId;
#ifdef Q_OS_MACOS
    // 只读取已完成的结果，不能在主线程等待后台核对。克隆前还会再次核验文件身份。
    if (sameSession && !cache->snapshot && cache->preparing.isFinished() && cache->preparing.resultCount() > 0)
        cache->snapshot = cache->preparing.result();
#endif
    const auto *snapshot = sameSession ? cache->snapshot.get() : nullptr;
    if (!file.open(snapshot)) {
        *error = QStringLiteral("无法保存本地会话：%1").arg(file.errorString());
        return false;
    }
    SessionWriter writer(file, sessions.size() == 1 ? cache : nullptr);
    bool ok = writer.append(HistoryStart);
    for (qsizetype i = 0; ok && i < sessions.size(); ++i)
        ok = (i == 0 || writer.append(",")) && writer.write(sessions.at(i));
    // 仍完整写入非活动槽位，写入任一段失败都不发布新文件或缓存。
    if (!ok || !writer.append("]}") || !file.commit()) {
        *error = QStringLiteral("本地会话保存失败：%1").arg(file.errorString());
        return false;
    }
    writer.publish();
    return true;
}

} // namespace exagent
