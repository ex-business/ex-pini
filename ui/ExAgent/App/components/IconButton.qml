pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

AbstractButton {
    id: root
    property url iconSource: ""
    property string iconName: "plus"
    property string tooltip: ""
    property color iconColor: Design.Theme.secondary
    property real iconSize: 16
    implicitWidth: Design.Theme.metrics.iconButtonSize
    implicitHeight: Design.Theme.metrics.iconButtonSize
    transform: Design.PressFeedback { button: root }
    hoverEnabled: true
    HoverHandler { cursorShape: Qt.PointingHandCursor; enabled: root.enabled }
    Accessible.name: tooltip
    ToolTip.visible: hovered && tooltip.length > 0
    ToolTip.text: tooltip
    ToolTip.delay: 500
    background: Rectangle {
        radius: Design.Theme.controlRadius
        border.color: root.visualFocus ? Design.Theme.secondary : "transparent"
        color: root.down ? Design.Theme.selected : root.hovered ? Design.Theme.hover : "transparent"
    }
    contentItem: Item {
        Image {
            anchors.centerIn: parent
            width: root.iconSize
            height: root.iconSize
            source: root.iconSource
            sourceSize: Qt.size(root.iconSize * 2, root.iconSize * 2)
            opacity: root.enabled ? 1 : 0.45
            visible: status === Image.Ready
            id: artwork
        }
        Design.Icon { visible: !artwork.visible; anchors.centerIn: parent; name: root.iconName; color: root.enabled ? root.iconColor : Design.Theme.muted; opacity: root.enabled ? 1 : 0.45; width: root.iconSize; height: root.iconSize }
    }
}
