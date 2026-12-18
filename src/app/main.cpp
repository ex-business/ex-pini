#include "plugins/git_worktree/parallel_command.h"
#include <QUuid>
#include <QSysInfo>
#include <cstdio>
#include "plugins/lan_nodes/http_worker.h"
#include "plugins/code_plugins/ui_session.h"
#include "plugins/code_plugins/script_worker.h"
#include "plugins/automation/background.h"
#include "plugins/network_workers/network_service.h"
#include "application/chat/chat_controller.h"
#include "plugins/computer_use/computer_cli.h"
#include "plugins/workbench_control/control_host.h"
#include "plugins/workbench_control/desktop_commands.h"
#include "plugins/workbench_control/control_cli.h"
#include "infrastructure/storage/history_migration.h"
#include <QStandardPaths>
#include "plugins/workspace_viewers/workspace_preview.h"
#include "plugins/workspace_viewers/html/safe_web_profile.h"
#include <QtWebEngineQuick>
#include "plugins/git_worktree/git_worktree_provider.h"
#include "scroll_diagnostics.h"
#include "profiled_application.h"
#include "pixel_scroll_filter.h"
#include "disclosure_input_filter.h"
#include "services/local/service_worker.h"
#include "plugins/team_directory/instance_profile.h"

#include "agent/codex/thread_input.h"
#include "agent/cli/session_binding.h"
#include <QJsonDocument>
#include <QGuiApplication>
#include <QFontDatabase>
#include <QQmlApplicationEngine>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QStyleHints>
#ifdef Q_OS_MACOS
#include "platform/macos/window_chrome.h"
#include "platform/macos/inactive_hover.h"
#endif

int main(int argc, char *argv[])
{
    if(argc>=2 && QByteArray(argv[1])=="parallel") return exagent::parallel::command(argc,argv);
    if(argc>=2 && QByteArray(argv[1])=="--remote-host-info") {
        QCoreApplication cli(argc,argv);
        const auto system=QSysInfo::kernelType()=="darwin"?QStringLiteral("Darwin"):
            QSysInfo::kernelType()=="linux"?QStringLiteral("Linux"):QSysInfo::kernelType();
        const auto machine=QSysInfo::currentCpuArchitecture()=="arm64"?QStringLiteral("arm64"):
            QSysInfo::currentCpuArchitecture()=="x86_64"?QStringLiteral("x86_64"):QSysInfo::currentCpuArchitecture();
        QJsonObject metadata{{"protocol",1},{"version","0.1.0"},{"system",system},{"machine",machine}};
        if(argc==3 && !QUuid(QString::fromUtf8(argv[2])).isNull()){
            cli.setOrganizationName("EX Business");cli.setApplicationName(QStringLiteral("Remote Host-")+QString::fromUtf8(argv[2]));
            metadata.insert("endpoint",exagent::control::descriptorPath());
        }
        const auto info=QJsonDocument(metadata).toJson(QJsonDocument::Compact);
        fwrite(info.constData(),1,size_t(info.size()),stdout);return 0;
    }
    if(argc>=2 && QByteArray(argv[1])=="--lan-http-worker") return exagent::lan::runHttpWorker(argc, argv);
    if(argc>=2 && QByteArray(argv[1])=="--plugin-worker")return exagent::plugins::runPluginWorker(argc,argv);
    if(argc>=2 && (QByteArray(argv[1])=="--automation-supervisor" || QByteArray(argv[1])=="automation-background")){
        QCoreApplication cli(argc,argv);cli.setOrganizationName("EX Business");cli.setApplicationName("EX Agent Code");
        return QByteArray(argv[1])=="--automation-supervisor"?exagent::automation::runSupervisor():exagent::automation::backgroundCli(cli.arguments().mid(2));
    }
    const bool remoteHost=argc==3 && QByteArray(argv[1])=="--remote-host" && !QUuid(QString::fromUtf8(argv[2])).isNull();
    if(argc>=2 && QByteArray(argv[1])=="--remote-host" && !remoteHost)return 2;
    if(remoteHost || (argc>=2 && QByteArray(argv[1])=="--automation-host"))qputenv("QT_QPA_PLATFORM","offscreen");
    if (argc >= 2 && QByteArray(argv[1]) == "control") {
        QCoreApplication cli(argc, argv);
        cli.setOrganizationName("EX Business"); cli.setApplicationName("EX Agent Code");
        return exagent::control::runCli(cli.arguments().mid(2));
    }
    // 命令行只连接本机提供方，无需初始化窗口、聊天存储和 WebEngine。
    if (argc >= 2 && QByteArray(argv[1]) == "computer") {
        QCoreApplication cli(argc, argv);
        return exagent::computer::runCli(cli.arguments().mid(2));
    }
    if(argc==3 && QByteArray(argv[1])=="--continue-agent-terminal") {
        QCoreApplication app(argc,argv);app.setOrganizationName("EX Business");app.setApplicationName("EX Agent Code");
        return exagent::cli::terminalContinuation(QJsonDocument::fromJson(QByteArray::fromBase64(argv[2])).object());
    }
    if (argc == 3 && QByteArray(argv[1]) == "--continue-codex-terminal") {
        QCoreApplication app(argc,argv);
        app.setOrganizationName("EX Business"); app.setApplicationName("EX Agent Code");
        return exagent::codex::terminalContinuation(QJsonDocument::fromJson(QByteArray::fromBase64(argv[2])).toVariant().toMap());
    }
    // 后台与IDE共用发行包，但进程入口、事件循环和生命周期独立。
    for (int index = 1; index < argc; ++index)
        if (QByteArray(argv[index]) == "--ipc-service" || QByteArray(argv[index]) == "--agent-worker") return exagent::runServiceWorker(argc, argv);
    // 诊断用渲染循环对比开关，只影响本次启动，不修改用户环境。
    for (int index = 1; index < argc; ++index) {
        if (QByteArray(argv[index]) == "--render-loop-basic") qputenv("QSG_RENDER_LOOP", "basic");
    }
    exagent::registerWorkspaceWebScheme();
    exagent::plugins::registerPluginScheme();
    QtWebEngineQuick::initialize();
    ProfiledApplication app(argc, argv);
    QCoreApplication::setOrganizationName("EX Business");
    QCoreApplication::setApplicationName(remoteHost?QStringLiteral("Remote Host-")+QString::fromUtf8(argv[2]):QStringLiteral("EX Agent Code"));
    QString instanceIdentity,instanceError;
    if(!exagent::teams::configureInstanceProfile(app,&instanceIdentity,&instanceError)){qCritical().noquote()<<instanceError;return 2;}
    // 品牌显示名独立于持久化标识，保留旧项目、会话和设置目录。
    QGuiApplication::setApplicationDisplayName(QStringLiteral("Pini Agent"));
    QCoreApplication::setApplicationVersion("0.1.0");
    if (app.arguments().contains("--migrate-history")) {
        QString error;
        if (exagent::migrateHistory(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation), &error)) return 0;
        qCritical().noquote() << error;
        return 1;
    }
    QQuickStyle::setStyle("Basic");
    // 小字号界面采用系统字体栅格化，避免缩放后的距离场文字发虚。
    QQuickWindow::setTextRenderType(QQuickWindow::NativeTextRendering);
    QGuiApplication::styleHints()->setColorScheme(Qt::ColorScheme::Light);

    const bool automationHost=remoteHost || app.arguments().contains("--automation-host");
    app.setProperty("automationHost",automationHost);QString handoffError;
    auto foregroundLease=automationHost?std::unique_ptr<QLockFile>{}:exagent::automation::foregroundLease(&handoffError);
    if(!handoffError.isEmpty()){qCritical().noquote()<<handoffError;return 2;}
    exagent::ChatController controller;
    controller.projects()->registerTaskProvider(new exagent::GitWorktreeProvider);
    exagent::control::Host control(controller);
    if(automationHost){
        app.setQuitOnLastWindowClosed(false);
        if(!control.ready())return 2;
        QObject::connect(&app,&QCoreApplication::aboutToQuit,&controller,&exagent::ChatController::flush);
        return app.exec();
    }
    new exagent::mesh::Service(control);
    // 只在桌面进程注册设计字体，主题仍优先使用用户的字体设置。
    if (!QFontDatabase::families().contains(QStringLiteral("Noto Sans SC")) &&
        QFontDatabase::addApplicationFont(QStringLiteral(":/fonts/NotoSansSC.ttf")) < 0)
        qWarning() << "加载界面字体失败，使用系统字体";
    QQmlApplicationEngine engine;
    exagent::installWorkspaceViewers(engine);
    const bool profiling = app.arguments().contains("--profile-scroll") || app.arguments().contains("--profile-disclosure");
    const QString diagnosticLabel = profiling ? QStringLiteral("滚动诊断 · PID %1").arg(app.applicationPid()) : instanceIdentity.isEmpty()?QString{}:QStringLiteral("实例 %1 · PID %2").arg(instanceIdentity.left(8)).arg(app.applicationPid());
    engine.setInitialProperties({{"controller", QVariant::fromValue(&controller)}, {"diagnosticLabel", diagnosticLabel}});
    QObject::connect(&engine, &QQmlApplicationEngine::objectCreationFailed, &app, [] {
        qCritical("聊天界面加载失败，请检查 QML 诊断。");
        QCoreApplication::exit(1);
    }, Qt::QueuedConnection);
    QObject::connect(&app, &QCoreApplication::aboutToQuit, &controller, &exagent::ChatController::flush);
    engine.loadFromModule("ExAgent.App", "Main");
    if (control.ready() && !engine.rootObjects().isEmpty())
        exagent::control::registerDesktop(control, engine.rootObjects().first());
if (!engine.rootObjects().isEmpty()) {
        if (auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first())) {
            if (auto *motion = engine.singletonInstance<QObject *>("ExAgent.App", "InteractionMotion"))
                new DisclosureInputFilter(window, motion);
        }
    }
#ifdef Q_OS_MACOS
    // 离屏宿主的窗口句柄不是 NSView，仅原生 Cocoa 窗口可安装系统交互。
    if (app.platformName() == QStringLiteral("cocoa") && !engine.rootObjects().isEmpty()) {
        if (auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first())) {
            configureMacWindowChrome(window);
            installMacInactiveHover(window);
            new PixelScrollFilter(window);
        }
    }
#endif
    if (profiling && !engine.rootObjects().isEmpty()) {
        if (auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first())) {
            auto *diagnostics = new ScrollDiagnostics(window);
            if (app.arguments().contains("--profile-disclosure")) {
                app.diagnostics = diagnostics;
                if (auto *trace = engine.singletonInstance<QObject *>("ExAgent.App", "PerformanceTrace"))
                    trace->setProperty("sink", QVariant::fromValue(static_cast<QObject *>(diagnostics)));
            }
            // 诊断订阅模型的真实展开变更，不在业务入口注入模拟点击。
            QObject::connect(controller.messages(), &QAbstractItemModel::dataChanged, diagnostics,
                [diagnostics, &controller](const QModelIndex &first, const QModelIndex &, const QList<int> &roles) {
                    if (roles.contains(exagent::MessageListModel::ExpandedRole))
                        diagnostics->recordDisclosure(controller.messages()->data(first, exagent::MessageListModel::ExpandedRole).toBool() ? 1 : 2);
                    else if (roles.contains(exagent::MessageListModel::GroupRole)) diagnostics->recordDisclosure(0);
                });
        }
    }
    return app.exec();
}
