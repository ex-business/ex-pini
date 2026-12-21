#pragma once
#include <QJsonObject>
namespace exagent::teams::orchestration {
// 人工需求进度，不替代执行审批和独立评审的既有门禁。
enum class RequirementState : int { Draft = 0, Review = 1, Confirmed = 2, Accepted = 3 };
bool validRequirements(const QJsonObject &root);
}
