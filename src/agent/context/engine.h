#pragma once
#include "domain/chat/chat_message.h"
#include <QJsonArray>
#include <QJsonObject>

namespace exagent::context {
inline constexpr int PromptLimit = 65536;
inline constexpr int HistoryCount = 64;
inline constexpr int HistoryBytes = 131072;

// 每次派发重新组装，禁止复用上个会话的可变上下文。
struct Turn {
    QString prompt;
    bool isolateHistory = false;
    QJsonArray history;
    QString reference;
    QStringList images;
    QJsonObject designElement;

    void attachTo(QJsonObject &request) const;
};

QString applySandboxHint(QString &prompt, const QVariantMap &configuration,
                         bool planning, bool writable, bool noWorkspace);
QString prepare(Turn &turn, const ChatSession &session, int account,
                const QString &directory, const QVariantMap &selection);
bool historyFits(const QJsonArray &messages);
}
