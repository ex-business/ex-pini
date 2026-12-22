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
// 分配来源独立保留。相同引用只装配一次，直接绑定与发布版继承不可相互覆盖。
enum class Origin { Employee = 1, Position = 2, Team = 3, Project = 4,
                    Direct = 5, Published = 6 };
enum class Requirement { Required = 1, Optional = 2 };
struct Binding {
  Origin origin;
  Requirement mode;
  QJsonObject pin;
  bool duplicate;
  bool conflict;
  QString label() const;
};
struct Resolution {
  QList<Binding> rows;
  QJsonArray ids;
  QJsonArray references() const;
};
Resolution resolve(const QJsonObject &catalog, const QString &team,
                   const QString &project, const QJsonArray &employee,
                   const QJsonArray &position, const QString &node = {},
                   const QJsonObject &plan = {});
QJsonArray applicable(const QJsonObject &catalog, const QString &team,
                      const QString &project, const QString &node,
                      QString *error);
} // namespace exagent::teams::skills
