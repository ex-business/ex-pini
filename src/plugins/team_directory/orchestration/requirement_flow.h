#pragma once
#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
namespace exagent::teams::orchestration {
// 缺证只表示尚不能判定交付，必须与已确认缺陷区分。
enum class VerificationDecision : int { Passed = 1, Rework = 2, Missing = 3 };
enum class EvidenceNeed : int { File = 1, Browser = 2, Execution = 3 };
enum class RequirementFlowState : int {
    Draft = 0,
    Active = 1,
    Paused = 2,
    Cancelled = 3,
    Complete = 4,
    Blocked = 5
};
enum class RequirementPhase : int {
    Draft = 0,
    Analysis = 1,
    Decomposition = 2,
    Review = 3,
    Development = 4,
    Verification = 5,
    Acceptance = 6,
    Complete = 7,
    Blocked = 8,
    Paused = 9,
    Cancelled = 10
};
QJsonObject requirementVerdict(const QString &text, bool scored, QString *error);
QJsonArray requirementBreakdown(const QString &text, QString *error);
bool validRequirementFlows(const QJsonObject &root);
QHash<QString, int> requirementWorkflowStates(const QJsonObject &root);
QJsonArray requirementFlowWorkflows(const QJsonObject &flow);
} // namespace exagent::teams::orchestration
