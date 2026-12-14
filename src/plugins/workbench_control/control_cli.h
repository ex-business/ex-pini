#pragma once
#include <QStringList>
namespace exagent::control {
QString descriptorPath();
int runCli(QStringList arguments, bool standard = false);
}
