#include "runtime/entry.h"
#include "runtime/pini_runtime.h"
#include "plugins/git_worktree/parallel_command.h"
#include "plugins/code_plugins/ui_session.h"
#include "plugins/plugin_lifecycle/plugin_manager.h"
#include "plugins/network_workers/network_service.h"
#include "plugins/computer_use/computer_cli.h"
#include "plugins/workbench_control/desktop_commands.h"
#include "infrastructure/storage/history_migration.h"
#include <QStandardPaths>
#include "plugins/workspace_viewers/workspace_preview.h"
#include "plugins/workspace_viewers/html/safe_web_profile.h"
#include <QtWebEngineQuick>
#include "scroll_diagnostics.h"
#include "profiled_application.h"
#include "pixel_scroll_filter.h"
#include "disclosure_input_filter.h"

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
    // 命令行只连接本机提供方，无需初始化窗口、聊天存储和 WebEngine。
    if (argc >= 2 && QByteArray(argv[1]) == "computer") {
        QCoreApplication cli(argc, argv);
        return exagent::computer::runCli(cli.arguments().mid(2));
    }
    if (const auto result = exagent::runtime::dispatch(argc, argv)) return *result;
    // 诊断用渲染循环对比开关，只影响本次启动，不修改用户环境。
    for (int index = 1; index < argc; ++index) {
        if (QByteArray(argv[index]) == "--render-loop-basic") qputenv("QSG_RENDER_LOOP", "basic");
    }
    exagent::registerWorkspaceWebScheme();
    exagent::plugins::registerPluginScheme();
    QtWebEngineQuick::initialize();
    ProfiledApplication app(argc, argv);
    QString instanceIdentity;
    if (!exagent::runtime::configureProfile(app, instanceIdentity)) return 2;
    // 品牌显示名独立于持久化标识，保留旧项目、会话和设置目录。
    QGuiApplication::setApplicationDisplayName(QStringLiteral("Pini Agent"));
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

    auto runtime = exagent::runtime::PiniRuntime::start(exagent::runtime::PiniRuntime::Mode::Desktop);
    if (!runtime) return 2;
    auto &controller = runtime->chat();
    auto &control = runtime->commands();
    if (auto *plugins = qobject_cast<exagent::plugins::Manager *>(controller.plugins()))
        plugins->enableDesktopViews();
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
