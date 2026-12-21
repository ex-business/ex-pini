#pragma once
#include "runtime/workflow/skill_reference.h"
#include <QJsonArray>
#include <QJsonObject>
#include <QString>
namespace exagent::teams::skills {
enum Source {
  Builtin = 1,
  Workspace = 2,
  Local = 3,
  ThirdParty = 4,
  Custom = 5
};
enum Scope { Team = 1, Position = 2, Employee = 3, Project = 4, Node = 5 };
QJsonObject reference(const QString &id, const QString &body, QString *error);

QJsonObject load(QString *error);
bool save(QJsonObject data, QString *error);
QString nodeKey(const QString &project, int version, const QString &id);
QJsonArray applicable(const QJsonObject &catalog, const QString &team,
                      const QString &project, const QString &node,
                      QString *error);
} // namespace exagent::teams::skills
