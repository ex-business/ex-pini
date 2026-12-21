pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

Switch {
    id: control
    implicitWidth: 40
    implicitHeight: Design.Theme.controlHeight
    padding: 0
    hoverEnabled: true
    indicator: Rectangle {
        x: 0; y: (control.height - height) / 2
        width: 40; height: 24; radius: 12
        color: control.checked ? Design.Theme.accent : Design.Theme.tokens.panelMid
        border.width: control.visualFocus ? 2 : 0
        border.color: Design.Theme.tokens.panelHighlight
        Rectangle {
            x: control.checked ? 19 : 3; y: 3; width: 18; height: 18; radius: 9
            color: control.checked ? Design.Theme.accentForeground : Design.Theme.background
            Behavior on x { NumberAnimation { duration: Design.Theme.pressDuration; easing.type: Easing.OutCubic } }
        }
    }
    contentItem: Item {}
}
