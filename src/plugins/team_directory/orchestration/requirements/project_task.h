#pragma once
#include <QJsonObject>
#include <QJsonArray>
#include <QSet>
namespace exagent::teams::orchestration {
inline constexpr qsizetype ActiveTaskLimit = 2048;
inline constexpr int GraphStepBudget = 64;
inline constexpr int GraphTaskLimit = 64;
// 余量足够走完本轮并再容纳一个满批时，无需在调度热路径逐图计算预留。
inline constexpr qsizetype TaskReservationWindow = GraphStepBudget + GraphTaskLimit;
qsizetype minimumRemaining(const QJsonObject &run);
QString graphIdentityIssue(const QJsonObject &root, const QString &id);
QString graphCapacityIssue(const QJsonObject &root, const QJsonObject &graph, bool localWeb);
QSet<QString> waitingForTaskCapacity(const QJsonObject &root);
bool validProjectTasks(const QJsonObject &root);
bool organizeProjectTask(QJsonObject &root, const QJsonObject &record, QString *error);
bool inheritProjectTask(QJsonObject &root, const QString &source, const QString &workflow, bool current, QString *error);
QSet<QString> relatedProjectWorkflows(const QJsonObject &root, const QJsonArray &workflows);
}
