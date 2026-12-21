#include "instance_profile.h"
#include <QUuid>
namespace exagent::teams {
QStringList agentWorkerArguments(){
    QStringList args{"--agent-worker"};const auto name=QCoreApplication::applicationName();
    const QString prefix="Pini Instance-";
    if(name.startsWith(prefix)&&!QUuid(name.mid(prefix.size())).isNull())args<<"--instance-profile"<<name.mid(prefix.size());
    return args;
}
bool configureInstanceProfile(QCoreApplication &app, QString *identity, QString *error) {
    identity->clear();
    error->clear();
    const auto args = app.arguments();
    const auto index = args.indexOf("--instance-profile");
    if (index < 0)
        return true;
    if (args.count("--instance-profile") != 1 || index + 1 >= args.size() ||
        QUuid(args[index + 1]).isNull() || args.contains("--remote-host")) {
        *error = QStringLiteral("--instance-profile 需要唯一的本地实例 UUID，不能与远程宿主入口混用。");
        return false;
    }
    *identity = QUuid(args[index + 1]).toString(QUuid::WithoutBraces);
    app.setApplicationName("Pini Instance-" + *identity);
    return true;
}
} // namespace exagent::teams
