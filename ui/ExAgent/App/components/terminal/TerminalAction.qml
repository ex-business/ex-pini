pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

AbstractButton {
    id: button
    property string glyph
    property bool primary: false
    property bool darkChrome: false
    hoverEnabled: true
    padding: 7
    leftPadding: 9
    rightPadding: 9
    implicitWidth: contentItem.implicitWidth + leftPadding + rightPadding
    implicitHeight: 30
    opacity: enabled ? 1 : 0.48
    background: Rectangle {
        radius: Design.Theme.controlRadius
        color: button.darkChrome ? (button.primary ? Design.Theme.terminalTokens.accent : button.checked ? Design.Theme.terminalTokens.selected : button.hovered || button.down ? Design.Theme.terminalTokens.hover : "transparent") : button.primary && !button.hovered ? Design.Theme.surface : button.checked || button.down ? Design.Theme.selected : button.hovered ? Design.Theme.hover : "transparent"
        border.width: button.visualFocus || button.primary ? 1 : 0
        border.color: button.darkChrome ? (button.visualFocus ? Design.Theme.terminalTokens.panelHighlight : Design.Theme.terminalTokens.border) : button.visualFocus ? Design.Theme.secondary : Design.Theme.border
    }
    contentItem: RowLayout {
        spacing: 6
        Design.Icon { name: button.glyph; implicitWidth: 15; implicitHeight: 15; color: label.color }
        Text { id: label; text: button.text; font.family: Design.Theme.font; font.pixelSize: Design.Theme.captionSize
            color: button.darkChrome ? (button.primary ? Design.Theme.terminalTokens.onAccent : button.checked ? Design.Theme.terminalTokens.text : Design.Theme.terminalTokens.secondary) : Design.Theme.text }
    }
    HoverHandler { cursorShape: Qt.PointingHandCursor }
}
