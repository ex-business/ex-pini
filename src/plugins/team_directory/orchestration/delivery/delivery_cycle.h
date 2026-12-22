#pragma once
#include "graph_delivery.h"
namespace exagent::teams::delivery {
// 仅在汇合后的需求验证或显式终审前启用。普通审批的用途保持不变。
bool cycleCheck(const QJsonObject &graph, const QString &node, bool requirementPreview = false);
int reservePrompt(const QJsonObject &graph, const QString &id);
QJsonObject collectionSource(const QJsonObject &root, const QJsonObject &run,
                             const QString &node, const QJsonArray &chain);
QString cyclePrompt(const QJsonObject &root, const QJsonObject &run,
                    const QJsonObject &token);
// 缺证、环境故障和人工输入均等待新信号，不计入开发返工次数。
enum class WaitReason : int { None = 0, Evidence = 1, Environment = 2, Input = 3 };
struct NextCheck {
  QString next, error;
  WaitReason wait = WaitReason::None;
};
NextCheck advanceCheck(const QJsonObject &root, const QJsonObject &run,
                       const QJsonObject &token, const QJsonObject &task,
                       const QString &next);
} // namespace exagent::teams::delivery
