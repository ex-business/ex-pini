#pragma once
#include <QJsonArray>
#include <QJsonObject>
#include <QString>
namespace exagent::teams::orchestration {
// 交付版本独立于需求修订号；提交范围冻结，交付必须经过原需求验收。
enum class ProjectVersionState : int { Draft = 0, Submitted = 1, Delivered = 2 };
class ProjectVersionRepository {
public:
    explicit ProjectVersionRepository(QString directory);
    QJsonObject read(QString *error) const;
    QString save(const QJsonObject &input, const QJsonObject &runtime, QString *error);
    bool annotate(const QJsonObject &input, const QJsonObject &runtime, QString *error);
private:
    bool write(const QJsonObject &root, QString *error) const;
    QString m_directory;
};
}
