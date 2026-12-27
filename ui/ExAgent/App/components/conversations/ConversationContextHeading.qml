pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

RowLayout {
    id: root
    required property string title
    signal closeRequested()
    spacing: 8
    Design.InterfaceLabel {
        Layout.fillWidth: true
        text: root.title
        color: Design.Theme.text
        font.pixelSize: Design.Theme.sectionSize
        font.weight: Font.Medium
        elide: Text.ElideRight
    }
    Design.IconButton {
        iconName: "close"
        iconSize: 20
        tooltip: Design.UiText.get("收起") + " · " + root.title
        onClicked: root.closeRequested()
    }
}
