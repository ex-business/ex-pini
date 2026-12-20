#include "pini_runtime.h"
#include "plugins/automation/background.h"
#include "plugins/git_worktree/git_worktree_provider.h"
#include <QCoreApplication>
#include <QDebug>

namespace exagent::runtime {

std::unique_ptr<PiniRuntime> PiniRuntime::start()
{
    QCoreApplication::instance()->setProperty("automationHost", true);
    // 只有持有项目锁并已开放认证端点的实例可以向桌面提供状态。
    auto runtime = std::unique_ptr<PiniRuntime>(new PiniRuntime);
    if (!runtime->commands().ready()) {
        qCritical() << "运行时未取得实例写入权或本机命令端点，请检查该实例是否已启动。";
        return {};
    }
    return runtime;
}

namespace {
// 内置插件注册时就可能查询任务提供方，必须先完成项目能力装配。
ChatController &prepareProjects(ChatController &chat)
{
    chat.projects()->registerTaskProvider(new GitWorktreeProvider);
    return chat;
}
}

PiniRuntime::PiniRuntime()
    : m_commands(prepareProjects(m_chat))
{
    QObject::connect(QCoreApplication::instance(), &QCoreApplication::aboutToQuit, &m_chat, &ChatController::flush);
}

} // namespace exagent::runtime
