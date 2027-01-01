pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 工作区工具有统一入口；菜单只发出意图，文件、浏览器和终端仍由各插件负责。
Design.ContextMenu {
    id: root
    property bool canChooseDirectory: false
    property bool hasWorkspace: false
    signal directoryRequested()
    signal filesRequested()
    signal browserRequested()
    signal agentBrowserRequested()
    signal terminalRequested()
    signal agentLaunchRequested()
    signal tasksRequested()
    signal layoutRequested()
    Design.ContextMenuItem { text: Design.UiText.get("打开目录…"); iconName: "folder"; enabled: root.canChooseDirectory; onTriggered: root.directoryRequested() }
    Design.ContextMenuItem { text: Design.UiText.get("浏览项目文件"); iconName: "files"; enabled: root.hasWorkspace; onTriggered: root.filesRequested() }
    Design.ContextMenuItem { text: Design.UiText.get("工作区终端"); iconName: "terminal"; onTriggered: root.terminalRequested() }
    Design.ContextMenuItem { text: Design.UiText.get("启动终端 Agent"); iconName: "agent"; onTriggered: root.agentLaunchRequested() }
    Design.ContextMenuItem { text: Design.UiText.get("工作区浏览器"); iconName: "globe"; onTriggered: root.browserRequested() }
    Design.ContextMenuItem { text: Design.UiText.get("Agent 浏览器"); iconName: "globe"; onTriggered: root.agentBrowserRequested() }
    Design.ContextMenuItem { text: Design.UiText.get("项目任务关联"); iconName: "branch"; onTriggered: root.tasksRequested() }
    Design.ContextMenuItem { text: Design.UiText.get("面板布局…"); iconName: "workspace"; onTriggered: root.layoutRequested() }
}
