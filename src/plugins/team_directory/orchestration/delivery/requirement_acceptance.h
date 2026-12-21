#pragma once
#include <QJsonArray>
#include <QJsonObject>
namespace exagent::teams::orchestration {
// 验收固定实际交付集合，任务追加或返工后旧结论不能继续放行。
QJsonArray acceptanceSources(const QJsonObject &root, const QJsonObject &flow);
QJsonObject acceptanceTask(const QJsonObject &root, const QJsonObject &flow);
bool acceptanceCurrent(const QJsonObject &root, const QJsonObject &flow);
bool acceptancePassed(const QJsonObject &root, const QJsonObject &flow);
bool validAcceptanceRounds(const QJsonObject &root, const QJsonObject &flow);
}
