pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 区分流程派发与实际发言。摘要只取已授权的任务名，绝不截取指令正文。
AbstractButton {
    id: root
    required property bool expanded
    property string taskTitle: ""
    property string employee: ""
    readonly property string actionLabel: Design.UiText.get(!enabled ? "执行指令" : expanded ? "收起执行指令" : "查看执行指令")
    readonly property string summary: [Design.UiText.get("执行记录"), taskTitle || employee].filter(Boolean).join(" · ")
    Accessible.name: actionLabel
    Accessible.description: [summary, taskTitle ? employee : ""].filter(Boolean).join(" · ")
    hoverEnabled: true
    implicitHeight: 28
    horizontalPadding: 8
    background: Rectangle {
        Design.HoverTint on color {}
        color: root.down ? Design.Theme.selected : root.hovered ? Design.Theme.hover : Qt.alpha(Design.Theme.hover, 0)
        radius: Design.Theme.controlRadius
        border.color: root.visualFocus ? Design.Theme.accent : "transparent"
    }
    contentItem: RowLayout {
        spacing: 8
        Design.Icon {
            name: "right"
            implicitWidth: 16; implicitHeight: 16
            rotation: root.expanded ? 90 : 0
            Design.DisclosureRotation on rotation {}
            color: Design.Theme.secondary
        }
        Label {
            Layout.fillWidth: true; Layout.minimumWidth: 0
            text: root.summary; textFormat: Text.PlainText; elide: Text.ElideRight
            font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
        }
        Label { text: root.actionLabel; font.pixelSize: Design.Theme.captionSize; color: root.enabled && (root.hovered || root.visualFocus || root.expanded) ? Design.Theme.accent : Design.Theme.secondary }
    }
}
