pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

// 导航模式使用次要选中态，直接读取主题颜色，避免非活动窗口的系统调色板降低对比度。
AbstractButton {
    id: root
    property bool railStyle: false
    property int captionSize: Design.Theme.bodySize
    hoverEnabled: true
    implicitWidth: Math.max(76, caption.implicitWidth + 20)
    implicitHeight: 32
    transform: Design.PressFeedback { button: root }
    contentItem: Text {
        id: caption
        elide: Text.ElideRight; font.family: Design.Theme.font; text: root.text; textFormat: Text.PlainText
        color: root.railStyle ? (root.checked ? Design.Theme.railText : Design.Theme.railSecondary) : root.checked ? Design.Theme.accent : Design.Theme.text; font.pixelSize: root.captionSize
        horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
    }
    background: Rectangle {
        radius: root.railStyle ? 9 : Design.Theme.controlRadius
        color: root.railStyle ? (root.checked ? Design.Theme.railHover : root.hovered ? Design.Theme.railTop : "transparent")
             : root.checked ? Design.Theme.selected : root.hovered ? Design.Theme.hover : "transparent"
        Behavior on color { enabled: Design.Theme.motionEnabled; ColorAnimation { duration: 90 } }
        border.color: root.visualFocus ? (root.railStyle ? Design.Theme.railFocus : Design.Theme.accent) : "transparent"
    }
}
