#pragma once

#include "application/chat/chat_controller.h"
#include "plugins/workbench_control/control_host.h"
#include <QLockFile>
#include <memory>

namespace exagent::runtime {

// 同一实例只允许一个写入方。桌面直接使用本地运行时，外部客户端通过已认证的 Host 操作。
class PiniRuntime final {
public:
    enum class Mode { Desktop, Background };
    static std::unique_ptr<PiniRuntime> start(Mode mode);
    ChatController &chat() { return m_chat; }
    control::Host &commands() { return m_commands; }

private:
    explicit PiniRuntime(std::unique_ptr<QLockFile> lease);

    // 严格按声明的逆序退出，先关闭命令端点，再释放会话和前台交接锁。
    std::unique_ptr<QLockFile> m_lease;
    ChatController m_chat;
    control::Host m_commands;
};

} // namespace exagent::runtime
