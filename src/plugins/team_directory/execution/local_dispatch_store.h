#pragma once
#include <QJsonObject>
#include <QString>
namespace exagent::teams {
enum class LocalDispatchState : int {
    Prepared = 0,
    Queued = 1,
    Starting = 2,
    Running = 3,
    Complete = 4,
    Failed = 5,
    Cancelled = 6,
    Uncertain = 7
};
class LocalDispatchStore {
  public:
    explicit LocalDispatchStore(QString directory);
    QJsonObject read(const QString &id, QString *error) const;
    bool create(const QString &id, const QJsonObject &context, QString *error);
    bool transition(const QString &id, int expectedRevision, LocalDispatchState state,
                    const QJsonObject &receipt, QString *error);

  private:
    QString m_directory;
};
} // namespace exagent::teams
