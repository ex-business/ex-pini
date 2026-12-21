#pragma once
#include <QJsonObject>
#include <QByteArray>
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

  private:
    QString m_directory;
    mutable QByteArray m_stamp;
    mutable QJsonObject m_cached;
};
} // namespace exagent::teams
