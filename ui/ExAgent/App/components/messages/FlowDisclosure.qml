pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 标题整行可按键或点击，切换只影响当前内容块。
Button {
    id: bar
    required property string label
    required property bool expanded
    implicitHeight: 34
    focusPolicy: Qt.StrongFocus
    Accessible.name: label + " " + action.text
    // 正文已展开时弱化格式栏，把视觉层级留给文档标题。
    readonly property bool reading: expanded && label === "Markdown"
    leftPadding: reading ? 0 : 10; rightPadding: 12
    background: Rectangle {
        radius: Design.Theme.controlRadius
        color: bar.hovered || bar.visualFocus ? Design.Theme.hover : bar.reading ? "transparent" : Design.Theme.surface
    }
    contentItem: RowLayout {
        spacing: 8
        Design.Icon {
            name: "right"; implicitWidth: 16; implicitHeight: 16
            color: Design.Theme.secondary; rotation: bar.expanded ? 90 : 0
            Design.DisclosureRotation on rotation {}
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true; text: bar.label; elide: Text.ElideRight
            textFormat: Text.PlainText; font.pixelSize: bar.reading ? Design.Theme.captionSize : Design.Theme.bodySize
            color: bar.reading ? Design.Theme.secondary : Design.Theme.text
        }
        Design.InterfaceLabel {
            id: action; font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
            text: Design.UiText.get(bar.expanded ? "收起" : "展开")
        }
    }
}
