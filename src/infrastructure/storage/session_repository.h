#pragma once

#include "domain/chat/chat_message.h"
#include <QHash>
#ifdef Q_OS_MACOS
#include <QFuture>
#endif
#include <memory>

namespace exagent {

struct SessionSnapshot;
// 仅复用单个会话中未变的大段正文，索引与权限信息一律重新生成。
struct SessionBodyCache {
    QString sessionId;
    struct Entry { QString text; QByteArray json; };
    QHash<QString, Entry> entries;
    std::shared_ptr<const SessionSnapshot> snapshot;
#ifdef Q_OS_MACOS
    QFuture<std::shared_ptr<const SessionSnapshot>> preparing;
    void prepare(const QString &path, const ChatSession &session);
#endif
};

class SessionRepository {
public:
    explicit SessionRepository(QString directory, QString filename = QStringLiteral("sessions.json"));
    QList<ChatSession> load(QString *error) const;
    bool save(const QList<ChatSession> &sessions, QString *error, SessionBodyCache *cache = nullptr) const;
    QString filePath() const;

private:
    QString m_directory;
    QString m_filename;
};

} // namespace exagent
