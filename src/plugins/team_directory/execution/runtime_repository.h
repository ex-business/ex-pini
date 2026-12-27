#pragma once
#include <QJsonObject>
#include <QJsonArray>
#include <QByteArray>
#include <QHash>
#include <QString>
#include <functional>
namespace exagent::teams {
// 运行账本与组织配置分开，任务完成不会使所有职级快照修订失效。
class RuntimeRepository {
  public:
    explicit RuntimeRepository(QString directory);
    QJsonObject read(QString *error) const;
    bool update(const std::function<bool(QJsonObject &, QString *)> &, QString *error);
    QString directory() const {
        return m_directory;
    }

    bool archived(const QString &id) const { return m_archives.contains(id); }

  private:
    struct Archive {
        QString digest;
        QByteArray stamp;
        qint64 size;
        QJsonObject run;
        QJsonArray tasks;
    };
    bool restore(QJsonObject &root) const;
    bool archive(QJsonObject &root, QString *error) const;
    bool unchanged() const;
    mutable QHash<QString,Archive> m_archives;
    QString m_directory;
    mutable QByteArray m_stamp;
    mutable QJsonObject m_cached;
};
} // namespace exagent::teams
