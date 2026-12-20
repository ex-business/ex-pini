#pragma once
#include "graph_delivery.h"
namespace exagent::teams::delivery {
// 仅在汇合后的需求验证或显式终审前启用。普通审批的用途保持不变。
bool cycleCheck(const QJsonObject &graph, const QString &node);
int reservePrompt(const QJsonObject &graph, const QString &id);
QString cyclePrompt(const QJsonObject &root, const QJsonObject &run,
                    const QJsonObject &token);
struct NextCheck {
  QString next, error;
};
NextCheck advanceCheck(const QJsonObject &root, const QJsonObject &run,
                       const QJsonObject &token, const QJsonObject &task,
                       const QString &next);
} // namespace exagent::teams::delivery
