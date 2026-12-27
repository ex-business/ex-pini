pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 主模块入口始终有文字，不让图形相近的图标承担全部导航含义。
AbstractButton {
    id: root
    required property string caption
    required property string iconName
    property string hint: caption
    property int badgeCount: 0
    property bool compact: false
    implicitWidth: 64; implicitHeight: compact ? 52 : 58
    leftPadding: 2; rightPadding: 2; topPadding: 6; bottomPadding: 6
    hoverEnabled: true; activeFocusOnTab: true
    Accessible.name: hint
    transform: Design.PressFeedback { button: root }
    HoverHandler { cursorShape: Qt.PointingHandCursor; enabled: root.enabled }
    ToolTip.visible: hovered; ToolTip.text: hint; ToolTip.delay: 500
    background: Rectangle {
        radius: Design.Theme.controlRadius
        color: root.checked ? Design.Theme.selected : root.hovered ? Design.Theme.hover : "transparent"
        border.color: root.visualFocus ? Design.Theme.accent : "transparent"
        Rectangle { visible: root.checked; x: 0; anchors.verticalCenter: parent.verticalCenter; width: 3; height: 18; radius: 1.5; color: Design.Theme.accent }
    }
    contentItem: ColumnLayout {
        spacing: 4
        Design.Icon { Layout.alignment: Qt.AlignHCenter; name: root.iconName; color: root.checked ? Design.Theme.accent : root.hovered ? Design.Theme.text : Design.Theme.secondary; implicitWidth: 20; implicitHeight: implicitWidth }
        Text {
            Layout.fillWidth: true; Layout.minimumWidth: 0
            horizontalAlignment: Text.AlignHCenter; textFormat: Text.PlainText
            text: root.caption; color: root.checked ? Design.Theme.accent : root.hovered ? Design.Theme.text : Design.Theme.secondary
            font.family: Design.Theme.font; font.pixelSize: Design.Theme.captionSize
            font.weight: root.checked ? Font.DemiBold : Font.Medium
            fontSizeMode: Text.Fit; minimumPixelSize: Design.Theme.badgeSize
        }
    }
    Rectangle {
        visible: root.badgeCount > 0
        anchors.top: parent.top; anchors.right: parent.right
        anchors.topMargin: 3; anchors.rightMargin: 3
        width: Math.max(16,label.implicitWidth+6); height: 16; radius: 8; color: Design.Theme.accent
        Text { id: label; anchors.centerIn: parent; text: root.badgeCount > 99 ? "99+" : root.badgeCount; color: Design.Theme.accentForeground; font.pixelSize: Design.Theme.badgeSize }
    }
}
