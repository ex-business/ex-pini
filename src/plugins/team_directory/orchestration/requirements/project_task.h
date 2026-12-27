#pragma once
#include <QJsonObject>
#include <QSet>
namespace exagent::teams::orchestration {
QString graphCapacityIssue(const QJsonObject &root);
bool validProjectTasks(const QJsonObject &root);
bool organizeProjectTask(QJsonObject &root, const QJsonObject &record, QString *error);
bool inheritProjectTask(QJsonObject &root, const QString &source, const QString &workflow, bool current, QString *error);
QSet<QString> relatedProjectWorkflows(const QJsonObject &root, const QJsonArray &workflows);
}
