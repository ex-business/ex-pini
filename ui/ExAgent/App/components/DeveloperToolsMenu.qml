pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.Chat
import ExAgent.App as Design

// 仅供开发者模式下的设置页打开，普通导航不承载此菜单。
Design.ContextMenu {
    id: root
    required property QtObject controller
    enabled: Design.WorkbenchPreferences.developerMode === 1
    Design.ContextMenuItem { text: Design.UiText.get("核对最近一次 Codex 执行"); enabled: !root.controller.previewMode && root.controller.projects.writable && !root.controller.agent.busy; onTriggered: root.controller.agent.reconcile() }
    Design.ContextMenu {
        title: Design.UiText.get("本地会话与展示资源")
        Design.ContextMenuItem { text: Design.UiText.get("预览消息样式"); iconName: "chat"; onTriggered: root.controller.showPreview() }
        Design.ContextMenuItem { text: Design.UiText.get("当前 ChatGPT 对话"); onTriggered: root.controller.showConversationPreview() }
        Design.ContextMenuItem { text: Design.UiText.get("长代码与历史展示"); iconName: "code"; onTriggered: root.controller.showLongPreview() }
        Design.ContextMenuItem { text: Design.UiText.get("长聊天展示 · 300 轮"); onTriggered: root.controller.showLargeChatPreview() }
        Repeater {
            model: root.controller.resourceConversations
            delegate: Design.ContextMenuItem {
                required property var modelData
                text: modelData.title + " · " + modelData.messageCount + " 条"
                onTriggered: root.controller.loadResourceConversation(modelData.id)
            }
        }
        Design.ContextMenuItem { iconName: "copy"; text: Design.UiText.get("复制本地会话文件路径"); onTriggered: root.controller.copyText(root.controller.storagePath) }
    }
    Design.ContextMenuItem {
        text: Design.UiText.get("运行后台通信任务"); iconName: "terminal"
        enabled: root.controller.backgroundTaskState !== 0 && root.controller.backgroundTaskState !== 1
        onTriggered: root.controller.runBackgroundTask()
    }
    Design.ContextMenuItem {
        text: Design.UiText.get("取消后台任务"); iconName: "close"
        enabled: root.controller.backgroundTaskState === 0 || root.controller.backgroundTaskState === 1
        onTriggered: root.controller.cancelBackgroundTask()
    }
    MenuSeparator {}
    Design.ContextMenuItem {
        text: Design.UiText.get("统计已加载会话"); iconName: "activity"
        enabled: root.controller.internalTaskState !== 0 && root.controller.internalTaskState !== 1
        onTriggered: root.controller.analyzeLoadedConversation()
    }
    Design.ContextMenuItem {
        text: Design.UiText.get("取消内部任务"); iconName: "close"
        enabled: root.controller.internalTaskState === 0 || root.controller.internalTaskState === 1
        onTriggered: root.controller.cancelInternalTask()
    }
    }
