import ExAgent.App as Design
import QtQuick
import QtQuick.Controls

TextField {
    id: field
    implicitHeight: Design.Theme.controlHeight
    leftPadding: 11; rightPadding: 11
    color: palette.text; placeholderTextColor: palette.placeholderText
    background: Rectangle {
        radius: Design.Theme.controlRadius; color: field.palette.base
        border.color: field.activeFocus ? field.palette.highlight : field.palette.mid
    }
}
