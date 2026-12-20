#pragma once
#include <QCoreApplication>
#include <QDir>
namespace exagent::runtime {
// 只从安装目录启动配套程序，禁止从工作区或 PATH 搜索同名宿主。
inline QString peer(QString name) {
#ifdef Q_OS_WIN
    name += ".exe";
#endif
    return QDir(QCoreApplication::applicationDirPath()).filePath(name);
}
}
