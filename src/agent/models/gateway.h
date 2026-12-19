#pragma once
#include "agent/runtime_run.h"
#include <QHash>
#include <functional>

namespace exagent::models {
// 网关负责适配器解析，运行占用、审批与事件背压仍由 Worker 处理。
class Gateway final {
public:
    using Factory = std::function<agent::RuntimeRun *(QJsonObject, QObject *)>;
    explicit Gateway(QHash<int, Factory> adapters = {});
    void registerAdapter(int account, Factory factory);
    agent::RuntimeRun *create(const QJsonObject &request, QObject *owner) const;

private:
    QHash<int, Factory> m_factories;
};
}
