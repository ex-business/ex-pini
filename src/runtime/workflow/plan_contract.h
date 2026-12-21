#pragma once
#include <QJsonObject>
namespace exagent::teams::orchestration {
enum class TaskPurpose : int { Work = 0, Planning = 1 };
enum class PlanState : int {
    Decision = 0,
    Running = 1,
    Review = 2,
    Complete = 3,
    Failed = 4,
    Cancelled = 5,
    Uncertain = 6,
    Paused = 7,
    Cancelling = 8
};
// 模型输出始终作为不可信计划数据，先校验并拓扑排序，不直接派发工具。
QJsonObject parsePlan(QString text, QString *error);
} // namespace exagent::teams::orchestration
