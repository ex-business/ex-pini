#include "pini_runtime.h"
#include "plugins/automation/background.h"
#include "plugins/git_worktree/git_worktree_provider.h"
#include <QCoreApplication>
#include <QDebug>

namespace exagent::runtime {

std::unique_ptr<PiniRuntime> PiniRuntime::start(Mode mode)
{
    const bool background = mode == Mode::Background;
    QCoreApplication::instance()->setProperty("automationHost", background);
    std::unique_ptr<QLockFile> lease;
    if (!background) {
        QString error;
        lease = automation::foregroundLease(&error);
        if (!error.isEmpty()) {
            qCritical().noquote() << error;
            return {};
        }
    }

    auto runtime = std::unique_ptr<PiniRuntime>(new PiniRuntime(std::move(lease)));
    // 桌面保留原有只读降级。无界面宿主若拿不到写锁或认证端点，不能伪装为已就绪。
    if (background && !runtime->commands().ready()) {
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

PiniRuntime::PiniRuntime(std::unique_ptr<QLockFile> lease)
    : m_lease(std::move(lease)), m_commands(prepareProjects(m_chat))
{
    QObject::connect(QCoreApplication::instance(), &QCoreApplication::aboutToQuit, &m_chat, &ChatController::flush);
}

} // namespace exagent::runtime
