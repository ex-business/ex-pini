#pragma once
#include <QJsonArray>
#include <QJsonObject>
namespace exagent::teams::workflow {
QJsonObject token(const QString &id, const QJsonArray &context = {},
                  const QJsonObject &loops = {}, const QJsonArray &frames = {});
QString branch(const QJsonArray &links, const QJsonObject &output,
               QString *error);
QString loop(const QJsonObject &node, const QJsonArray &links,
             QJsonObject &token);
bool fork(const QJsonObject &node, const QJsonArray &links, QJsonObject &token,
          QJsonArray &tokens, QJsonObject &forks, QString *error);
QJsonArray appendUnique(QJsonArray values, const QJsonArray &extra);
bool join(QJsonObject token, qsizetype index, QJsonArray &tokens,
          QJsonObject &forks);
} // namespace exagent::teams::workflow
