#pragma once
#include <QJsonObject>
namespace exagent::teams {
// 消息方案复用同一存储契约预校验，不能等确认写盘时才发现基础字段无效。
bool validStoredWorkflowGraph(const QJsonObject &record);
} // namespace exagent::teams
