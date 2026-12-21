#pragma once
#include <QJsonObject>
#include <QString>

namespace exagent::teams::orchestration {
// 批注独立保存，不修改冻结的需求修订或任务运行账本。
class RequirementDocumentNotes {
public:
    explicit RequirementDocumentNotes(QString directory);
    QJsonObject read(QString *error) const;
    bool append(const QJsonObject &record, QString *error) const;
    static QString digest(const QJsonObject &version);
private:
    QString m_directory;
};
}
