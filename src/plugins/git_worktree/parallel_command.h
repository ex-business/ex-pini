#pragma once
#include <QFile>
#include <QProcess>
#include <QCoreApplication>
#include <QJsonDocument>
#include <QJsonObject>

namespace exagent::parallel {
// 客户端与命令行共享同一份内嵌脚本。路径和版本逐项传参，不拼接 shell。
inline QStringList arguments(const QStringList &args) {
    QFile script(":/worktree-setup/parallel.rb");
    if (!script.open(QIODevice::ReadOnly)) return {};
    return QStringList{"--disable-gems", "-e", QString::fromUtf8(script.readAll()), "--"} + args;
}
inline int command(int argc, char **argv) {
    QCoreApplication cli(argc,argv);
    const auto args = arguments(cli.arguments().mid(2));
    if (args.isEmpty()) return 1;
    return QProcess::execute("ruby", args);
}
}
