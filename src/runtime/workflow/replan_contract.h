#pragma once
#include <QJsonObject>
namespace exagent::teams::orchestration {
enum class ReplanPolicyState : int { Paused = 0, Enabled = 1, Exhausted = 2, Error = 3 };
enum class ReplanRoundState : int { Planning = 0, DraftReady = 1, Failed = 2, Uncertain = 3 };
bool validReplanning(const QJsonObject &root);
} // namespace exagent::teams::orchestration
