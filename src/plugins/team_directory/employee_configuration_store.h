#pragma once
#include <QJsonObject>
#include <QString>

namespace exagent::teams {
// 记忆范围是自有契约；项目知识不能被当作员工全局偏好读取。
enum class EmployeeMemoryScope : int { Employee = 1, Team = 2, Project = 3 };

class EmployeeConfigurationStore {
  public:
    explicit EmployeeConfigurationStore(QString directory);
    QJsonObject read(const QString &member, QString *error) const;
    bool save(const QString &member, int revision, const QJsonObject &next, QString *error) const;
    static bool valid(const QJsonObject &record);
    static QJsonObject visible(const QJsonObject &record, const QString &team, const QString &project);
  private:
    QString m_directory;
    bool safe(const QString &member) const;
};
}
