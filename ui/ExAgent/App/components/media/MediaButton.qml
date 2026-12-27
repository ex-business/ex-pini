pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

AbstractButton {
    id: control
    property bool inverted: false
    property string iconName: ""
    implicitHeight: 32
    implicitWidth: iconName.length ? 34 : label.implicitWidth + 22
    transform: Design.PressFeedback { button: control }
    hoverEnabled: true
    Accessible.name: text
    Accessible.onPressAction: if (enabled) clicked()
    contentItem: Item {
        Design.Icon { anchors.centerIn: parent; visible: control.iconName.length > 0; name: control.iconName; width: 18; height: 18; color: control.inverted ? Design.Theme.mediaTokens.text : Design.Theme.text; opacity: control.enabled ? 1 : 0.4 }
        Text { id: label; anchors.fill: parent; visible: !control.iconName.length; text: control.text; font.pixelSize: Design.Theme.captionSize; color: control.inverted ? (control.enabled ? Design.Theme.mediaTokens.text : Design.Theme.mediaTokens.muted) : control.enabled ? Design.Theme.text : Design.Theme.muted; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter }
    }
    ToolTip.visible: hovered && iconName.length > 0
    ToolTip.text: text
    ToolTip.delay: 500
    background: Rectangle { radius: Design.Theme.controlRadius; color: control.inverted ? (control.hovered || control.down || control.activeFocus ? Design.Theme.mediaTokens.hover : "transparent") : control.down ? Design.Theme.selected : control.hovered || control.activeFocus ? Design.Theme.hover : "transparent"; border.color: control.activeFocus ? Design.Theme.secondary : "transparent" }
    HoverHandler { cursorShape: Qt.PointingHandCursor; enabled: control.enabled }
}
