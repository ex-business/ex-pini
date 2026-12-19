#pragma once

#include <QString>
#include <optional>

class QCoreApplication;

namespace exagent::runtime {
// 已识别的工作进程、命令行与后台宿主在初始化桌面前返回，未匹配才进入桌面。
std::optional<int> dispatch(int argc, char **argv);
bool configureProfile(QCoreApplication &app, QString &identity, const QString &remote = {});
int runLocal(int argc, char **argv);
}
