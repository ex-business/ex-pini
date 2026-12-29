#pragma once
#include <QJsonObject>
namespace exagent::teams::routes {
enum Intent { Default = 0, Bug = 1, Review = 2, Feature = 3 };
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
