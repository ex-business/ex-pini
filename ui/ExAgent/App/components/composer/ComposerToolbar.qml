pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.Chat
import QtQuick.Layouts
import ExAgent.App as Design

RowLayout {
    id: root
    required property QtObject agent
    required property var controller
    signal accessSelected()
    function openPlanningAccess() { planningAccess.openMenu() }
    property bool configurable
    signal settingsRequested()
    signal profilesRequested()
    signal prRequested()
    property bool followingPr: false
    property bool prDecision: false
    signal relayRequested()
    property bool relayAvailable: false
    property bool employeeChat: false
    property bool canAppend: false
    signal guideRequested()
    property bool hasText: false
    property bool textSendButton: false
    property bool showEngine: true
    property string employeeName: ""
    property string employeeLabel: ""
    signal employeeRequested()
    property bool canPaste: false
    signal sendRequested()
    property bool canAttach: false
    property bool hasImages: false
    signal attachRequested()
    signal pasteRequested()
    signal newChatRequested()
    signal previewRequested()
    signal longPreviewRequested()
    // 工具栏仅表达界面意图，由 Composer 连接编辑器和会话控制器。
    Layout.fillWidth: true
    spacing: 8
    Design.DialogAction {
        visible: root.followingPr
        text: Design.UiText.get(root.prDecision ? "PR 待决定" : "PR 跟进中")
        onClicked: root.prRequested()
    }
    Design.IconButton {
        id: attachButton
        // 窄面板中保留更多菜单入口，不能挤掉排队和停止操作。
        visible: root.width >= (root.agent.busy ? 560 : 420)
        iconName: "image"
        iconSize: 18
        iconColor: root.hasImages ? Design.Theme.accent : Design.Theme.secondary
        tooltip: Design.UiText.get("添加图片…")
        enabled: root.canAttach
        onClicked: root.attachRequested()
    }
    Design.IconButton {
        id: moreButton
        iconName: "plus"; tooltip: "更多操作"
        onClicked: moreMenu.popup(moreButton, 0, -moreMenu.height)
        Design.ContextMenu {
            id: moreMenu
            Design.ContextMenuItem {
                visible: root.relayAvailable || root.employeeChat || root.followingPr
                text: Design.UiText.get("PR 跟进")
                iconName: "branch"
                onTriggered: root.prRequested()
            }
            Design.ContextMenuItem {
                visible: !attachButton.visible
                text: Design.UiText.get("添加图片…")
                iconName: "image"
                enabled: root.canAttach
                onTriggered: root.attachRequested()
            }
            Design.ContextMenuItem { text: "粘贴"; iconName: "copy"; shortcutLabel: Qt.platform.os === "osx" ? "⌘V" : ""; enabled: root.canPaste; onTriggered: root.pasteRequested() }
            Design.ContextMenuItem {
                visible: root.relayAvailable
                text: Design.UiText.get("模型接力")
                iconName: "branch"
                enabled: root.configurable && !root.agent.busy
                onTriggered: root.relayRequested()
            }
            Design.ContextMenuItem { text: Design.UiText.get("账号与用量"); iconName: "activity"; enabled: root.configurable && !root.agent.terminalAgent; onTriggered: root.profilesRequested() }
            Design.ContextMenuItem { text: Design.UiText.get("原生 Agent 设置"); iconName: "terminal"; enabled: !!root.agent.terminalAgent && !root.agent.busy; onTriggered: root.settingsRequested() }
            Design.ContextMenuItem { text: Design.UiText.get("新聊天"); iconName: "new"; shortcutLabel: Qt.platform.os === "osx" ? "⌘N" : ""; onTriggered: root.newChatRequested() }
        }
    }
    Design.PlanningAccessButton {
        id: planningAccess
        controller: root.controller
        onFocusRequested: root.accessSelected()
    }
    RowLayout {
        visible: !planningAccess.applicable
        spacing: 4
        Design.Icon { name: "shield"; color: Design.Theme.warning; implicitWidth: 13; implicitHeight: 13 }
        Text { text: root.agent.terminalAgent ? (root.agent.nativeAvailable ? Design.UiText.get("原生聊天") + " · " + Design.UiText.get(root.agent.nativeSettings.fullAccess ? "完全访问" : root.agent.nativeSettings.write ? "工作区写入" : "只读") : Design.UiText.get("终端续接")) : Design.UiText.get(!root.agent.account ? "本地" : root.agent.fullAccess ? "完全访问" : root.agent.workspaceWrite ? "工作区写入" : "只读"); color: Design.Theme.warning; font.pixelSize: Design.Theme.captionSize }
    }
    // 同项目内切换任职放在输入区。保留权限标记，避免模型或员工身份混淆。
    Button {
        id: employeeButton
        visible: !!root.employeeName
        Layout.minimumWidth: 0
        Layout.maximumWidth: Math.min(180, Math.max(56,root.parent.width * 0.3))
        implicitHeight: 30
        leftPadding: 6; rightPadding: 6
        Accessible.name: Design.UiText.get("切换员工") + " · " + root.employeeName
        ToolTip.visible: hovered
        ToolTip.text: root.employeeLabel
        ToolTip.delay: 450
        onClicked: root.employeeRequested()
        background: Rectangle {
            radius: Design.Theme.controlRadius
            color: employeeButton.hovered || employeeButton.visualFocus ? Design.Theme.hover : "transparent"
        }
        contentItem: RowLayout {
            spacing: 4
            Text {
                Layout.fillWidth: true; Layout.minimumWidth: 0
                text: root.employeeName; textFormat: Text.PlainText; elide: Text.ElideRight
                font.pixelSize: Design.Theme.captionSize; color: Design.Theme.text
            }
            Design.Icon { name: "down"; implicitWidth: 12; implicitHeight: 12; color: Design.Theme.secondary }
        }
    }
    Item { Layout.fillWidth: true }
    Button {
        id: engineButton
        Layout.minimumWidth: 0
        Layout.maximumWidth: Math.max(48,root.parent.width*0.36)
        visible:root.showEngine && !root.agent.busy
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        Accessible.name: "会话执行设置"
        enabled: root.configurable && !root.agent.busy
        onClicked: root.settingsRequested()
        background: Rectangle { radius: Design.Theme.controlRadius; color: engineButton.hovered ? Design.Theme.hover : "transparent" }
        contentItem: RowLayout {
            spacing: 5
            Text { Layout.fillWidth: true; Layout.minimumWidth: 0; elide: Text.ElideRight; text: root.agent.terminalAgent || (root.agent.account ? (root.agent.model || (root.agent.account === 7 ? "ACP Agent" : root.agent.account === 6 ? "模型 API" : root.agent.account === 3 ? "OpenAI API" : "Codex")) : "本地聊天"); color: Design.Theme.text; font.pixelSize: Design.Theme.captionSize }

            Design.Icon { name: "down"; implicitWidth: 12; implicitHeight: 12 }
        }

    }

    Design.SendButton {
        textual:root.textSendButton && !root.agent.busy
        running: root.agent.busy
        stopping: root.agent.stopping
        objectName: "sendMessage"
        hasText: root.hasText && (!root.agent.terminalAgent || root.agent.nativeAvailable)
        onTriggered: { if (root.agent.busy) root.agent.stop(); else root.sendRequested() }
    }
    Design.DialogAction {
        visible: root.agent.busy && root.canAppend && root.agent.canGuide && !root.hasImages
        enabled: root.hasText
        quiet: true
        text: Design.UiText.get("立即引导")
        onClicked: root.guideRequested()
    }
    Design.DialogAction {
        visible: root.agent.busy && root.canAppend
        enabled: root.hasText
        primary: true
        text: Design.UiText.get("排队")
        onClicked: root.sendRequested()
    }
}
