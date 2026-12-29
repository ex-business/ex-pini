#pragma once
#include "domain/chat/chat_message.h"
#include <QJsonObject>
namespace exagent::teams::dialogue {
enum class Proposal { Control = 8, Delivery = 9 };
enum class Action { Pause = 1, Resume = 2, Cancel = 3 };
QString continuity(const ChatSession &session);
QJsonObject snapshot(const QJsonObject &root, const QString &project, const QString &requirement, int revision, bool planner, const QString &team);
QString guidance(const QJsonObject &context, bool launch, bool planner);
QString actionLabel(int operation);
}
