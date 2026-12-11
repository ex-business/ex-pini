#pragma once
#include <QJsonObject>
#include <QString>

namespace exagent::teams::orchestration {
// 批注独立保存，不修改冻结的员工成果或任务运行账本。
class TaskDocumentNotes {
public:
    explicit TaskDocumentNotes(QString directory);
    QJsonObject read(QString *error) const;
    bool append(const QJsonObject &record, QString *error) const;
private:
    QString m_directory;
};
}
