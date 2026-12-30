pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.Chat
import ExAgent.App as Design

// 仅保留作用于当前会话的动作；全局入口由导航栏承载。
Design.ContextMenu {
    id: root
    required property QtObject controller
    signal sharingRequested()
    signal mailRequested()
    signal attachRequested()
    signal organizeRequested()
    signal terminalContinueRequested()
    Design.ContextMenuItem { text: Design.UiText.get("共享当前会话…"); iconName: "link"; onTriggered: root.sharingRequested() }
    Design.ContextMenuItem {
        text: Design.UiText.get("在终端继续"); iconName: "terminal"
        // 展开菜单时按当前会话核对终端绑定，关闭时无需读取。
        enabled: { if (!root.visible) return false; const selected = root.controller.currentSessionId; const busy = root.controller.agent.busy; const account = root.controller.agent.account; const binding = root.controller.agent.terminalBinding(root.controller.workspacePath); return !busy && (!!binding.threadId || !!binding.source) }
        onTriggered: root.terminalContinueRequested()
    }
    Design.ContextMenuItem { text: Design.UiText.get("会话通信"); iconName: "chat"; enabled: root.controller.projects.writable && !root.controller.previewMode; onTriggered: root.mailRequested() }
    Design.ContextMenuItem { text: Design.UiText.get("仅将图片加入会话记录…"); iconName: "image"; enabled: root.controller.projects.writable; onTriggered: root.attachRequested() }
    Design.ContextMenuItem {
        text: Design.UiText.get("整理会话…"); iconName: "folder"
        enabled: root.controller.projects.writable && !root.controller.previewMode && root.controller.messages.count > 0
        onTriggered: root.organizeRequested()
    }
}
