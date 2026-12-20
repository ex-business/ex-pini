#include "entry.h"
#include "desktop/server.h"
#include "plugins/network_workers/network_service.h"
#include "pini_runtime.h"
#include "agent/cli/session_binding.h"
#include "agent/codex/thread_input.h"
#include "plugins/automation/background.h"
#include "plugins/lan_nodes/http_worker.h"
#include "plugins/team_directory/instance_profile.h"
#include "plugins/workbench_control/control_cli.h"
#include "forward.h"
#include <QGuiApplication>
#include <QJsonDocument>
#include <QSysInfo>
#include <QUuid>
#include <cstdio>

namespace exagent::runtime {
namespace {
constexpr auto Version = "0.1.0";
}

bool configureProfile(QCoreApplication &app, QString &identity, const QString &remote)
{
    // 与既有桌面共用实例命名和目录规则，独立运行不能另建一份默认项目索引。
    app.setOrganizationName("EX Business");
    app.setApplicationName(remote.isEmpty() ? QStringLiteral("EX Agent Code") : QStringLiteral("Remote Host-") + remote);
    app.setApplicationVersion(Version);
    QString error;
    if (!teams::configureInstanceProfile(app, &identity, &error)) {
        qCritical().noquote() << error;
        return false;
    }
    return true;
}

namespace {
int runBackground(int argc, char **argv, const QString &remote = {})
{
    // 现有插件仍依赖 Qt Gui 类型。后台不装配 WebEngine、QML 场景或窗口命令。
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QGuiApplication app(argc, argv);
    app.setQuitOnLastWindowClosed(false);
    QString identity;
    if (!configureProfile(app, identity, remote)) return 2;
    auto runtime = PiniRuntime::start();
    if (!runtime) return 2;
    // 远程受控主机不暴露本地桌面接口。项目写锁和调度服务在桌面断开后继续存在。
    if(remote.isEmpty()){
        new mesh::Service(runtime->commands());
        if(!desktop::serve(runtime->commands())){
            qCritical()<<"无法建立本机桌面通道。";
            return 2;
        }
    }
    qInfo() << "Pini Runtime 已就绪，进程号" << app.applicationPid();
    return app.exec();
}
}

int runLocal(int argc, char **argv)
{
    // 先校验原始参数，防止误拼实例选项时回退到默认数据目录。
    if (argc != 1 && !(argc == 3 && QByteArray(argv[1]) == "--instance-profile"
                       && !QUuid(QString::fromUtf8(argv[2])).isNull())) {
        qCritical() << "用法：pini-runtime [--instance-profile UUID]";
        return 2;
    }
    return runBackground(argc, argv);
}

std::optional<int> dispatch(int argc, char **argv)
{
    if (argc < 2) return {};
    const QByteArray command(argv[1]);
    if (command == "--remote-host-info") {
        // 探测仅返回旧协议的系统与端点信息，不能提前占用目标实例的写锁。
        QCoreApplication cli(argc, argv);
        const auto kernel = QSysInfo::kernelType();
        const auto system = kernel == "darwin" ? QStringLiteral("Darwin")
                          : kernel == "linux" ? QStringLiteral("Linux") : kernel;
        QJsonObject metadata{{"protocol", 1}, {"version", Version}, {"system", system},
                             {"machine", QSysInfo::currentCpuArchitecture()}};
        if (argc == 3 && !QUuid(QString::fromUtf8(argv[2])).isNull()) {
            cli.setOrganizationName("EX Business");
            cli.setApplicationName(QStringLiteral("Remote Host-") + QString::fromUtf8(argv[2]));
            metadata.insert("endpoint", control::descriptorPath());
        }
        const auto info = QJsonDocument(metadata).toJson(QJsonDocument::Compact);
        fwrite(info.constData(), 1, size_t(info.size()), stdout);
        return 0;
    }
    // 旧调用方可继续使用主程序入口，插件与执行请求转交配套进程。
    if (command == "--lan-http-worker") return lan::runHttpWorker(argc, argv);
    if (command == "--plugin-worker") {
        QCoreApplication app(argc, argv);
        return forwardTo("pini-plugin-host", argv);
    }
    if (command == "control" || command == "--automation-supervisor" || command == "automation-background") {
        QCoreApplication cli(argc, argv);
        cli.setOrganizationName("EX Business");
        cli.setApplicationName("EX Agent Code");
        if (command == "control") return control::runCli(cli.arguments().mid(2));
        if (command == "--automation-supervisor") return automation::runSupervisor();
        return automation::backgroundCli(cli.arguments().mid(2));
    }
    if (argc == 3 && (command == "--continue-agent-terminal" || command == "--continue-codex-terminal")) {
        QCoreApplication app(argc, argv);
        app.setOrganizationName("EX Business");
        app.setApplicationName("EX Agent Code");
        const auto payload = QJsonDocument::fromJson(QByteArray::fromBase64(argv[2]));
        if (command == "--continue-agent-terminal") return cli::terminalContinuation(payload.object());
        return codex::terminalContinuation(payload.toVariant().toMap());
    }
    if (command == "--remote-host") {
        if (argc != 3 || QUuid(QString::fromUtf8(argv[2])).isNull()) return 2;
        return runBackground(argc, argv, QString::fromUtf8(argv[2]));
    }
    for (int i = 1; i < argc; ++i)
        if (QByteArray(argv[i]) == "--ipc-service" || QByteArray(argv[i]) == "--agent-worker")
        {
            QCoreApplication app(argc, argv);
            return forwardTo("pini-runtime", argv);
        }
    // 迁移是一次性操作，保留桌面原有的迁移优先级，不能意外启动常驻宿主。
    for (int i = 1; i < argc; ++i)
        if (QByteArray(argv[i]) == "--migrate-history") return {};
    // 保留已安装监督进程传入的宿主入口和参数顺序。
    for (int i = 1; i < argc; ++i)
        if (QByteArray(argv[i]) == "--automation-host") return runBackground(argc, argv);
    return {};
}

} // namespace exagent::runtime
