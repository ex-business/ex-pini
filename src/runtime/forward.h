#pragma once
#include "peer.h"
#include <QFile>
#include <QProcess>
#ifdef Q_OS_UNIX
#include <unistd.h>
#endif
namespace exagent::runtime {
// 兼容旧的工作进程启动方式。保持原标准流，避免认证材料进入命令参数。
inline int forwardTo(const QString &name, char **argv) {
    const auto program = peer(name);
#ifdef Q_OS_UNIX
    auto path = QFile::encodeName(program);
    argv[0] = path.data();
    execv(argv[0], argv);
#else
    Q_UNUSED(argv);
    QProcess process;
    process.setProcessChannelMode(QProcess::ForwardedChannels);
    process.setInputChannelMode(QProcess::ForwardedInputChannel);
    process.start(program, QCoreApplication::arguments().mid(1));
    if (process.waitForFinished(-1) && process.exitStatus() == QProcess::NormalExit)
        return process.exitCode();
#endif
    qCritical().noquote() << "无法启动配套程序，请检查安装目录" << name;
    return 2;
}
}
