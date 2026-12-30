#pragma once
#include <QJsonObject>
namespace exagent::teams::orchestration {
// 同一授权内自动续接第二阶段，保留第一阶段的回执与依赖，不重置全局容量或重试次数。
inline int capacityStages(const QJsonObject &run) {
    return run["continuousPolicy"]==1 && run["managerPolicy"]==1 ? 2 : 1;
}
inline int taskCapacity(const QJsonObject &run) { return 64*capacityStages(run); }
inline int eventCapacity(const QJsonObject &run) { return 512*capacityStages(run); }
}
