#pragma once
#include <QCoreApplication>
namespace exagent::teams {
// 独立客户端实例拥有独立项目、凭据引用、团队与设置目录，不共享可写会话索引。
bool configureInstanceProfile(QCoreApplication &application, QString *identity, QString *error);
QStringList agentWorkerArguments();
} // namespace exagent::teams
