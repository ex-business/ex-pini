#pragma once
#include "agent/context/engine.h"

namespace exagent::operations {
// 每个模型共用同一份能力说明。技能只描述操作，不能替代任职、工作区或客户端授权。
inline QString instructions() {
    return QStringLiteral(
        "\n内置技能 pini-operations（默认可用）。当用户要求操作 Pini 时，结合当前会话理解省略、追问与改口。"
        "先核对对象、项目、版本和权限。缺参只追问必要信息。已有任务优先续接，不重复启动。"
        "若宿主明确提供已授权控制通道，用 skills.operations 按 prefix 发现能力，skills.describe 按 method 查参数，"
        "已授权 CLI 用 pini skill list [模块]、pini skill describe 模块.动作、pini skill call 模块.动作 --stdin（按 inputSchema 输入 JSON），只用当前实例，核对回执和业务状态。"
        "禁止自行寻找控制端点、凭据、代替用户批准或越权。缺少通道时仅用本轮可用的提案协议，否则说明限制。"
        "有副作用先展示影响并按原规则确认，状态未知先查证，不能把建议或打开页面当作执行成功。"
        "后台派发任务严格沿用任务输出格式，禁止附加客户端指令。\n");
}

inline QString interactive() {
    return QStringLiteral(
        "\n仅用户主动请求操作客户端时，优先使用当前会话已有业务提案。客户端动作需在说明后单独给出一个"
        "以三个反引号和 pini-open 开始、三个反引号结束的代码块，块内仅一行动作，可带一个空格和参数。"
        "打开 teams flows notifications files terminal browser search fileSearch history tasks activity supervision "
        "mobile sharing lan ssh bots network mail；settings0 到 settings6 依次为外观、布局、聊天、编辑器、终端、Agent、插件。"
        "主题 light midnight sakura forest aurora paper dark，语言 en zh-CN，动画 motionOn motionOff。"
        "newProject 项目名，previewFile 工作区相对路径，editorSize 数字 或 terminalSize 数字（10到24），换行 wrapOn wrapOff。"
        "安装或升级本机插件用 pluginInstall 绝对目录 或 pluginUpgrade 绝对目录，安装不授权。"
        "pluginApprove、pluginEnable、pluginDisable 后跟 local.开头的插件ID，逐项单独确认。"
        "添加 SSH 主机用 sshAdd 别名 显示名称（名称可省略），只保存已有 SSH 别名。"
        "lanOn 或 lanOff 切换局域网节点功能。mobileStart 端口 或 mobileStop 管理本机回环接入。"
        "缺目录或别名先询问。严禁在聊天中收集密钥、密码或邀请码。不得混用多个协议。");
}

// 不挤掉用户正文、权限约束或任务输出契约。优先保留默认技能，再按需附加交互协议。
inline void attach(QString &prompt, bool actions) {
    const auto common = instructions();
    if (prompt.size() + common.size() > context::PromptLimit)
        return;
    prompt += common;
    if (actions) {
        const auto desktop = interactive();
        if (prompt.size() + desktop.size() <= context::PromptLimit)
            prompt += desktop;
    }
}
}
