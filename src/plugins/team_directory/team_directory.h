#pragma once
#include "application/project/project_navigator.h"
#include "plugins/team_directory/directory/team_repository.h"
#include <QObject>
#include <QPointer>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>
#include <memory>
namespace exagent::teams {
class TeamDirectory : public QObject {
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(QVariantMap data READ data NOTIFY changed)
    Q_PROPERTY(QString error READ error NOTIFY changed)
    Q_PROPERTY(exagent::ProjectNavigator *projects READ projects WRITE setProjects NOTIFY changed)
  public:
    explicit TeamDirectory(QObject *parent = nullptr);
    QVariantMap data() const {
        return m_data.toVariantMap();
    }
    QString error() const {
        return m_error;
    }
    ProjectNavigator *projects() const {
        return m_projects.data();
    }
    void setProjects(ProjectNavigator *value) {
        if (m_projects == value)
            return;
        m_projects = value;
        emit changed();
    }
    Q_INVOKABLE void reload();
    Q_INVOKABLE bool put(const QString &collection, const QVariantMap &record, int expectedRevision);
    QVariantMap previewConversationChanges(const QString &team, const QVariantList &operations, int revision, bool allowCreate = false) const;
    bool applyConversationChanges(const QString &team, const QVariantList &operations, int revision, bool allowCreate = false);
    Q_INVOKABLE QString createId() const;
    Q_INVOKABLE QVariantMap previewExecution(const QString &memberId) const;
  signals:
    void changed();

  private:
    QVariantMap previewExecutionSnapshot(const QJsonObject &data, const QString &memberId) const;
    friend class TeamRuntime;
    bool installProjectTeam(QJsonObject next,const QString &project,const QString &workspace,QString *error);
    bool validate(const QJsonObject &, QString *) const;
    std::unique_ptr<TeamRepository> m_repository;
    QJsonObject m_data;
    QString m_error;
    QPointer<ProjectNavigator> m_projects;
};
} // namespace exagent::teams
