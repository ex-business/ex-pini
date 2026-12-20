#pragma once
#include <QJsonArray>
#include <QJsonObject>
#include <QStringList>
namespace exagent::teams::orchestration {
// 控制节点独立于 Agent 工作任务；数值状态在持久化和 QML 中一致。
enum class GraphNodeKind : int {
  Employee = 1,
  Condition = 2,
  Parallel = 3,
  Loop = 4,
  Approval = 5,
  End = 6
};
enum class GraphRunState : int {
  Running = 1,
  Paused = 2,
  Complete = 4,
  Failed = 5,
  Cancelled = 6,
  Uncertain = 7
};
enum class GraphTokenState : int {
  Ready = 0,
  Task = 1,
  Approval = 2,
  Complete = 3,
  Fork = 4
};
QStringList validateDraftGraph(const QJsonObject &graph);
QStringList validateExecutionGraph(const QJsonObject &graph);
bool validGraphRuns(const QJsonObject &root);
bool validGraphRunsWith(const QJsonObject &root, bool (*validDelivery)(const QJsonObject &));
// 分支仅比较前序结构化产出，不执行表达式、脚本或 Shell。
bool graphCondition(const QString &rule, const QJsonObject &output,
                    bool *matches, QString *error);
QJsonObject graphOutput(const QString &result, QString *error);
} // namespace exagent::teams::orchestration
