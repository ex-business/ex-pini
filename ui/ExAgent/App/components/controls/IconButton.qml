pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

AbstractButton {
    id: root
    // 导航区沿用系统箭头，项目树由整行绘制悬停底色。
    property bool navigationButton: false
    property bool rowHighlight: false
    property url iconSource: ""
    property string iconName: "plus"
    property string tooltip: ""
    property color iconColor: navigationButton ? Design.Theme.railText : Design.Theme.secondary
    property real iconSize: 16
    implicitWidth: Design.Theme.metrics.iconButtonSize
    implicitHeight: Design.Theme.metrics.iconButtonSize
    transform: Design.PressFeedback { button: root }
    hoverEnabled: true
    HoverHandler { cursorShape: Qt.PointingHandCursor; enabled: root.enabled && !root.navigationButton }
    Accessible.name: tooltip
    ToolTip.visible: hovered && tooltip.length > 0
    ToolTip.text: tooltip
    ToolTip.delay: 500
    background: Rectangle {
        radius: Design.Theme.controlRadius
        border.color: root.visualFocus ? (root.navigationButton ? Design.Theme.railFocus : Design.Theme.secondary) : "transparent"
        Design.HoverTint on color { id: tint; tracking: root.navigationButton && !root.rowHighlight && root.hovered }
        color: root.navigationButton
             ? (root.down ? Design.Theme.railSelected : tint.highlighted ? Design.Theme.railHover : Qt.alpha(Design.Theme.railHover, 0))
             : root.down ? Design.Theme.selected : root.hovered ? Design.Theme.hover : Qt.alpha(Design.Theme.hover, 0)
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
        Design.Icon { navigation: root.navigationButton; visible: !artwork.visible; anchors.centerIn: parent; name: root.iconName; color: root.enabled ? (root.navigationButton && root.down ? Design.Theme.railSelectedText : root.iconColor) : Design.Theme.muted; opacity: root.enabled ? 1 : 0.45; width: root.iconSize; height: root.iconSize }
    }
}
