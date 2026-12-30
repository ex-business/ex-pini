pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

Design.WorkbenchDialog {
    id: dialog
    required property QtObject controller
    // 隐藏的输入区不订阅工具栏状态。会话切换仍同步撤销跟进，弹窗独立核对操作状态。
    required property bool toolbarVisible
    readonly property bool employeeSession: toolbarVisible && !!controller.currentSessionId && monitor.isEmployee(controller.currentSessionId)
    property string ownerSession: ""
    function clearFollow() { monitor.stop(); address.clear(); close() }
    readonly property bool following: (toolbarVisible || visible) && monitor.following
    readonly property bool decision: (toolbarVisible || visible) && monitor.decision
    title: Design.UiText.get("PR 跟进")
    modal: true
    anchors.centerIn: Overlay.overlay
    preferredHeight: 326
    width: Math.min(544, Overlay.overlay ? Overlay.overlay.width-32 : 544)
    readonly property var monitor: controller.prFollow
    Connections {
        target: dialog.controller
        function onSessionChanged() {
            // 会话切换时收回授权，避免沿用上一会话的配置。
            if (dialog.ownerSession !== dialog.controller.currentSessionId) dialog.clearFollow()
        }
    }
    onAboutToShow: ownerSession = controller.currentSessionId
    onOpened: if (!monitor.following) address.forceActiveFocus()
    contentItem: ColumnLayout {
        spacing: 10
        Design.InterfaceLabel { text: Design.UiText.get("GitHub PR 链接") }
        Design.DialogInput {
            id: address
            Layout.fillWidth: true
            maximumLength: 512
            readOnly: dialog.following
            Accessible.name: Design.UiText.get("GitHub PR 链接")
            placeholderText: "https://github.com/owner/repo/pull/42"
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true; wrapMode: Text.Wrap
            text: Design.UiText.get("检查失败或请求修改时，自动交给本会话的 Agent 分析。")
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Design.Theme.captionSize
            color: Design.Theme.secondary
            text: Design.UiText.get("仅限当前只读会话，每个提交自动处理两轮。会使用模型额度，不会自动合并。")
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
            color: dialog.decision ? Design.Theme.danger : Design.Theme.secondary
            text: Design.UiText.get((dialog.visible && monitor.notice) || "开启后每分钟检查一次，可随时停止。")
        }
    }
    footer: Design.WorkbenchDialogActions {
        primaryText: Design.UiText.get(!dialog.following ? "开启跟进" : dialog.decision ? "再处理一轮" : "立即检查")
        secondaryText: dialog.following ? "停止跟进" : ""
        primaryEnabled: dialog.visible && !monitor.loading && !!address.text.trim()
        onCancelled: dialog.close()
        onSecondaryRequested: monitor.stop()
        onPrimaryRequested: {
            if (monitor.following) monitor.check(monitor.decision)
            else monitor.start(address.text)
        }
    }
}
