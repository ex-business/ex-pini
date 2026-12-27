pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs as Dialogs
import QtQuick.Layouts
import ExAgent.App as Design

Button {
    id: root
    required property var controller
    readonly property var runtime: controller.teamRuntime
    readonly property string session: controller.previewMode ? "" : controller.currentSessionId
    property var access: ({})
    readonly property bool applicable: !!session && access.session === session
    readonly property bool writing: access.mode === 1
    property string failure: ""
    signal focusRequested()
    visible: applicable
    enabled: !controller.agent.busy && controller.projects.writable
    implicitHeight: 30
    leftPadding: 5
    rightPadding: 5
    text: Design.UiText.get(writing ? "工作区写入" : "只读")
    Accessible.name: Design.UiText.get("执行权限") + " · " + text
    ToolTip.visible: hovered
    ToolTip.delay: 450
    ToolTip.text: access.path || Design.UiText.get("仅当前会话，重启后恢复只读")
    background: Rectangle {
        radius: Design.Theme.controlRadius
        color: root.hovered || root.visualFocus ? Design.Theme.hover : "transparent"
    }
    contentItem: RowLayout {
        spacing: 4
        Design.Icon { name: "shield"; color: label.color; implicitWidth: 14; implicitHeight: 14 }
        Text { id: label; text: root.text; color: root.writing ? Design.Theme.accent : Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize }
        Design.Icon { name: "down"; color: label.color; implicitWidth: 12; implicitHeight: 12 }
    }
    function refresh() {
        access = session && runtime ? runtime.planningAccess(session) : ({})
    }
    function reset() {
        menu.close()
        failure = ""
        refresh()
    }
    onSessionChanged: reset()
    onRuntimeChanged: Qt.callLater(reset)
    Component.onCompleted: refresh()
    Connections {
        target: root.runtime
        function onPlanningAccessChanged() { root.refresh() }
    }
    function choose(mode, target) {
        // 菜单以打开时的会话为准。切换项目后不将旧目录应用到新会话。
        if (!session || menu.owner !== session) return
        const result = runtime.selectPlanningAccess(session, mode, target.workspace || "", target.path || "")
        failure = result.error || ""
        refresh()
        if (!failure) focusRequested()
    }
    onClicked: openMenu()
    function openMenu() {
        refresh()
        if (!applicable || !enabled || !visible) return
        menu.owner = session
        menu.popup(root, 0, -menu.implicitHeight - 6)
    }
    Dialogs.FolderDialog {
        id: picker
        property string owner: ""
        title: Design.UiText.get("绑定项目目录并启用当前会话写入")
        onAccepted: {
            // 系统选择器可能跨越导航或后台状态变化，提交时由宿主再核对。
            if (!owner || owner !== root.session || !root.enabled) return
            const result = root.runtime.bindPlanningFolder(owner, selectedFolder)
            root.failure = result.error || ""
            root.refresh()
            if (!root.failure) root.focusRequested()
        }
    }
    Design.ContextMenu {
        id: menu
        property string owner: ""
        implicitWidth: 324
        Design.ContextMenuItem {
            text: Design.UiText.get("只读")
            iconName: root.writing ? "" : "check"
            onTriggered: root.choose(0, {})
        }
        Design.ContextMenuItem {
            visible: !(root.access.options || []).length
            enabled: root.access.canBind === true
            iconName: enabled ? "folder" : ""
            text: Design.UiText.get("工作区写入") + " · " +
                  Design.UiText.get(enabled ? "选择并绑定目录…" : "请检查工作区和写入授权。")
            onTriggered: {
                if (!menu.owner || menu.owner !== root.session) return
                picker.owner = menu.owner
                picker.open()
            }
        }
        Design.ContextMenuItem {
            visible: (root.access.options || []).some(item => item.path !== root.access.path)
            text: Design.UiText.get("更换目录会开启新的模型线程，消息保留")
            enabled: false
        }
        Instantiator {
            model: root.access.options || []
            delegate: Design.ContextMenuItem {
                required property var modelData
                iconName: root.writing && root.access.workspace === modelData.workspace ? "check" : "folder"
                readonly property string folder: modelData.path.split("/").pop()
                readonly property bool duplicate: (root.access.options || []).some(item =>
                    item.workspace !== modelData.workspace && item.path.split("/").pop() === folder)
                text: Design.UiText.get("工作区写入") + " · " + (duplicate ? modelData.path : folder)
                Accessible.description: modelData.path
                ToolTip.visible: hovered
                ToolTip.text: modelData.path
                onTriggered: root.choose(1, modelData)
            }
            onObjectAdded: (index, item) => menu.insertItem(index + 1, item)
            onObjectRemoved: (index, item) => menu.removeItem(item)
        }
    }
    ToolTip {
        visible: !!root.failure
        text: Design.UiText.error(root.failure)
        timeout: 4500
        onClosed: root.failure = ""
    }
}
