#pragma once
#include <QJsonObject>
#include <QString>
#include "agent/memory/engine.h"

namespace exagent::teams {
class EmployeeConfigurationStore {
  public:
    static constexpr qsizetype SkillCharacterLimit = 16000;
    explicit EmployeeConfigurationStore(QString directory);
    QJsonObject read(const QString &member, QString *error) const;
    bool save(const QString &member, int revision, const QJsonObject &next, QString *error) const;
    static bool valid(const QJsonObject &record);
    static QJsonObject visible(const QJsonObject &record, const memory::Access &access);
  private:
    QString m_directory;
    bool safe(const QString &member) const;
};
}
