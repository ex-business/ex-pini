pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 同一条消息只保留一个展开入口；摘要、复制与正文共享原始记录，不拼接其他消息。
ColumnLayout {
    id: root
    required property var controller
    required property var record
    required property string threadSession
    property string evidenceTask: ""
    property string identity: ""
    property string employee: ""
    property bool expanded: false
    property bool raw: false
    onIdentityChanged: raw = false
    readonly property bool reply: record.role === 2
    readonly property bool operation: record.role === 3 || record.role === 4
    readonly property string summary: operation
        ? (record.title || (content.sections[0]?.format === "JSON" ? Design.UiText.get("执行记录") : content.supported ? record.text : "") || Design.UiText.get("执行记录")).replace(/\s+/g, " ").trim()
        : reply ? (employee || Design.UiText.get("AI 回复")) : Design.UiText.get("任务指令")
    signal toggleRequested()
    signal executionRequested()
    spacing: root.operation ? 4 : 10
    HoverHandler { id: hover }
    RowLayout {
        Layout.fillWidth: true
        spacing: 6
        AbstractButton {
            id: heading
            Layout.fillWidth: true
            implicitHeight: 32
            hoverEnabled: true
            focusPolicy: root.reply ? Qt.NoFocus : Qt.StrongFocus
            Accessible.name: root.summary
            Accessible.description: root.reply ? "" : Design.UiText.get(root.expanded ? "收起内容" : "展开内容")
            onClicked: if (!root.reply) { detailHeight.arm(); root.toggleRequested() }
            background: Rectangle {
                radius: Design.Theme.controlRadius
                Design.HoverTint on color {}
                color: heading.hovered && !root.reply ? Design.Theme.hover : Qt.alpha(Design.Theme.hover, 0)
            }
            contentItem: RowLayout {
                spacing: 8
                Design.DefaultAvatar {
                    visible: root.reply
                    identity: root.summary
                    Layout.preferredWidth: 28; Layout.preferredHeight: 28
                }
                Design.Icon {
                    visible: !root.reply
                    name: root.record.role === 3 ? "terminal" : root.record.role === 4 ? "clock" : "file"
                    implicitWidth: 16; implicitHeight: 16
                    color: root.reply ? Design.Theme.text : Design.Theme.muted
                }
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    text: root.summary; textFormat: Text.PlainText; elide: Text.ElideRight
                    font.pixelSize: Design.Theme.bodySize; font.weight: root.reply ? Font.DemiBold : Font.Normal
                    color: root.reply ? Design.Theme.text : Design.Theme.secondary
                }
                Design.Icon {
                    visible: !root.reply
                    name: "right"
                    rotation: root.expanded ? 90 : 0
                    Design.DisclosureRotation on rotation {}
                    implicitWidth: 12; implicitHeight: 12
                    color: Design.Theme.muted
                }
            }
        }
        Design.InterfaceLabel {
            text: Qt.formatDateTime(new Date(root.record.time), "hh:mm")
            font.pixelSize: Design.Theme.captionSize; color: Design.Theme.muted
        }
        Design.IconButton {
            visible: content.supported
            iconName: "copy"; tooltip: Design.UiText.get("复制完整消息")
            implicitWidth: 28; implicitHeight: 28
            // 保留键盘焦点入口；悬停或聚焦后显现，不让每条记录常驻一排按钮。
            opacity: hover.hovered || activeFocus ? 1 : 0
            onClicked: root.controller.copyText(root.record.text || "")
        }
        Design.IconButton {
            id: options
            visible: content.supported
            iconName: "dots"; tooltip: Design.UiText.get("更多操作")
            implicitWidth: 28; implicitHeight: 28
            opacity: hover.hovered || activeFocus || menu.visible ? 1 : 0
            onClicked: menu.popup(options, 0, options.height)
        }
    }
    Design.InterfaceLabel {
        visible: root.record.role === 1 && !root.expanded
        Layout.fillWidth: true; Layout.leftMargin: 24
        text: Design.UiText.get("查看本次任务的完整指令与上下文")
        textFormat: Text.PlainText; elide: Text.ElideRight; maximumLineCount: 2; wrapMode: Text.Wrap
        font.pixelSize: Design.Theme.bodySize; color: Design.Theme.secondary
    }
    Item {
        id: detailViewport
        visible: root.reply || implicitHeight > 0
        clip: detailHeight.running
        enabled: root.reply || root.expanded
        Design.DisclosureHeight on implicitHeight { id: detailHeight; manual: true }
        Layout.fillWidth: true
        implicitHeight: !root.reply && !root.expanded ? 0 : root.operation ? Math.min(420, content.implicitHeight) : content.implicitHeight
        Rectangle { visible: root.operation; x: 7; width: 1; height: parent.height; color: Design.Theme.border }
        // 工具输出在消息内部滚动，讨论正文保持自然高度，不让一条长输出占满整个会话。
        ScrollView {
            id: output
            anchors.fill: parent; anchors.leftMargin: root.operation ? 24 : root.reply && root.width >= 510 ? 36 : 0
            clip: true; contentWidth: availableWidth
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ScrollBar.vertical.policy: root.operation ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
            Design.MessageFlowBody {
                evidenceTask: root.reply ? root.evidenceTask : ""
                id: content
                width: output.availableWidth
                controller: root.controller; source: root.record.text || ""; identity: root.identity
                threadSession: root.threadSession
                externalRaw: true
                raw: root.raw
                showActions: false
                collapsible: root.reply
            }
        }
    }
    Design.DialogAction {
        visible: root.record.truncated === 1 || !!root.record.hasImages
        quiet: true; text: Design.UiText.get(root.record.hasImages ? "在原执行会话查看图片" : "内容较长，查看原执行会话")
        onClicked: root.executionRequested()
    }
    Design.ContextMenu {
        id: menu
        Design.ContextMenuItem {
            text: Design.UiText.get(root.raw ? "排版阅读" : "查看原文")
            onTriggered: { root.raw = !root.raw; if (!root.reply && !root.expanded) root.toggleRequested() }
        }
        Design.ContextMenuItem { text: Design.UiText.get("复制完整消息"); onTriggered: root.controller.copyText(root.record.text || "") }
    }
}
