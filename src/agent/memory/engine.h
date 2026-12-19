#pragma once
#include <QJsonArray>
#include <QJsonObject>
#include <QString>

namespace exagent::memory {
enum class Scope : int { Employee = 1, Team = 2, Project = 3, Session = 4 };
enum class Operation : int { Set = 1, Remove = 2 };

// 所有身份由宿主按本次获准的任职解析。任务没有员工配置会话 ID。
struct Access {
    QString member, team, project, session;
    bool readProject = false;
    bool proposeProject = false;
    QString owner(Scope scope) const;
};

bool valid(const QJsonArray &records, const QString &member);
QJsonArray visible(const QJsonArray &records, const Access &access);
QString taskReferences(const QJsonArray &records, const Access &access);
bool changes(const Access &access, const QJsonArray &operations, const QString &message, const QString &source,
             const QString &timestamp, QJsonArray &records, QJsonArray *rows, QString *error);
} // namespace exagent::memory
