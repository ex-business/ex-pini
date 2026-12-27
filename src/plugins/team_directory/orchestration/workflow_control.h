#pragma once
#include <QJsonObject>
#include <QHash>
#include <QSet>
#include <QString>
namespace exagent::teams::orchestration {
enum class WorkflowControl : int { Active = 0, Paused = 1, Cancelled = 2 };
class WorkflowControlIndex {
  public:
    explicit WorkflowControlIndex(const QJsonObject &root);
    int value(const QString &workflow) const { return m_states.value(workflow,int(WorkflowControl::Active)); }
    bool hasWork(const QString &workflow) const { return m_unfinished.contains(workflow); }
  private:
    QHash<QString,int> m_states;
    QSet<QString> m_unfinished;
};
bool controlSlotsFull(const QJsonObject &root);
bool validWorkflowControls(const QJsonObject &root);
// 自动规划继承源批次控制，防止暂停后从另一条派发路径继续推进。
int workflowControl(const QJsonObject &root, const QString &workflow);
} // namespace exagent::teams::orchestration
