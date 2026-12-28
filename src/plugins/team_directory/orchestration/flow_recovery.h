#pragma once
#include <QJsonObject>
#include <QSet>

namespace exagent::teams::orchestration {
// 故障分类独立于业务决策，执行失败不得据此判定交付不通过。
inline constexpr int maxRecoveries = 12;
struct StartupRetry {
    int remaining = 0;
    qint64 next = 0;
    QString reason;
};
StartupRetry startupRetry(const QJsonObject &graph, const QJsonObject &task, const QJsonObject &record);
enum class FlowFault : int {
  None = 0,
  Execution = 1,
  Interrupted = 2,
  Unknown = 3,
  Precondition = 4,
  Rework = 5,
  Protocol = 6,
  MissingEvidence = 7
};
enum class Recovery : int {
  None = 0,
  Resume = 1,
  Reconcile = 2,
  Exhausted = 3,
  Check = 4
};
QSet<QString> currentRequirementWorkflows(const QJsonObject &flow);
FlowFault classifyStep(const QJsonObject &task);
bool validCheckpoints(const QJsonObject &task, QSet<QString> &dispatches, bool graphTask);
QJsonObject recoveryStatus(const QJsonObject &root, const QJsonObject &flow);
// 断点记录谁触发了下一轮，不用任务失败状态猜测操作来源。
enum class RetryOrigin : int { Manual = 1, Automatic = 2, Evidence = 3 };
void requeue(QJsonObject &task, RetryOrigin origin);
bool retryParallel(QJsonObject &root, const QJsonObject &run, const QString &dispatch, QString *error);
bool supplementEvidence(QJsonObject &root, QJsonObject task, QString *error);
bool resumeSteps(QJsonObject &root, QJsonObject &flow, QString *error);
QString recoveryInstructions(const QJsonObject &task);
QString correctionPlan(const QJsonObject &verdict);
} // namespace exagent::teams::orchestration
