#pragma once
#include <QJsonObject>
#include <QString>
namespace exagent::teams {
// 云端适配器以后实现同一版本化仓储契约，领域层不依赖本地路径或 HTTP。
class TeamRepository {
  public:
    virtual ~TeamRepository() = default;
    virtual QJsonObject read(QString *error) const = 0;
    virtual bool save(const QJsonObject &data, int expectedRevision, QString *error) = 0;
};
class LocalTeamRepository final : public TeamRepository {
  public:
    explicit LocalTeamRepository(QString directory);
    QJsonObject read(QString *error) const override;
    bool save(const QJsonObject &, int expectedRevision, QString *error) override;
    static QJsonObject empty();

  private:
    QString m_directory;
};
} // namespace exagent::teams
