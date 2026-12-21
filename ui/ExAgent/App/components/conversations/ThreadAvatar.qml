pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

Rectangle {
    id: avatar
    required property string employee
    property bool waiting: false
    property bool verified: false
    implicitWidth: 26
    implicitHeight: 26
    radius: width / 2
    readonly property color ink: waiting ? Design.Theme.warning : verified
        ? (Design.Theme.dark ? "#65c8aa" : "#12765e") : Design.Theme.accent
    color: Qt.tint(Design.Theme.sidebar, Qt.alpha(ink, Design.Theme.dark ? 0.22 : 0.12))
    Design.InterfaceLabel {
        anchors.centerIn: parent
        text: Array.from(avatar.employee.trim())[0] || "·"
        textFormat: Text.PlainText
        color: avatar.ink
        font.pixelSize: 12
        font.weight: Font.Medium
    }
}
