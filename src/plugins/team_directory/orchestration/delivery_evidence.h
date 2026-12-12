#pragma once
#include <QJsonObject>
namespace exagent::teams::orchestration {
bool needsEvidence(const QJsonObject &root, const QJsonObject &task);
QString evidenceInstructions(const QJsonObject &root, const QJsonObject &task);
bool validEvidence(const QJsonValue &records);
QString verifyDelivery(const QJsonObject &root, QJsonObject &task, const QString &directory, bool capture);
}
