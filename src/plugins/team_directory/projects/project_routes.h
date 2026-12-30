#pragma once
#include <QJsonObject>
namespace exagent::teams::routes {
enum Intent { Default = 0, Bug = 1, Review = 2, Feature = 3 };
// 仅从宿主已确认的启动记录读取，模型与普通流程不得自行填入。
QJsonObject exchangeLink(const QString &project, const QString &batch);
QJsonObject managerBinding(const QJsonObject &batch);
bool csvCaptureAllowed(const QJsonObject &batch);
bool freezeOriginalFiles(QJsonObject &batch,QString *error);
bool checkOriginalFiles(const QJsonObject &batch,QString *error);
QString takeoverEvidence(const QJsonObject &batch, const QString &path);
QString runKey(const QString &project, const QString &requirement,
               int revision);
QJsonObject selectedRoute(const QJsonObject &config, int intent);
QString webStandards(const QJsonObject &graph,bool &invalidStandards);
QString webFallback();
QString browserWorkspace(const QJsonObject &graph);
QJsonObject load(QString *error);
QJsonObject config(const QJsonObject &store, const QString &project);
QJsonObject version(const QJsonObject &store, const QString &id, int number);
QString validate(const QJsonObject &store, const QJsonObject &directory,
                 const QString &project, const QJsonObject &config);
QJsonArray catalog(const QJsonObject &store);
} // namespace exagent::teams::routes
