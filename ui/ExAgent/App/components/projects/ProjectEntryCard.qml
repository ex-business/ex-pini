pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

AbstractButton {
    id: root
    property string title
    property string detail
    property string iconName: "folder"
    property color badgeColor: Design.Theme.secondary
    property string badge
    hoverEnabled: true
    implicitHeight: 66
    Accessible.name: title + (detail ? " · " + detail : "")
    background: Rectangle { radius: Design.Theme.controlRadius; color: root.checked ? Design.Theme.selected : root.hovered ? Design.Theme.hover : Design.Theme.surface; border.color: root.visualFocus ? Design.Theme.accent : Design.Theme.border }
    contentItem: RowLayout {
        anchors.fill: parent; anchors.margins: 12; spacing: 12
        Design.Icon { name: root.iconName; implicitWidth: 18; implicitHeight: 18 }
        ColumnLayout {
            Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 4
            Text { textFormat: Text.PlainText; text: root.title; Layout.fillWidth: true; elide: Text.ElideRight; color: Design.Theme.text; font.pixelSize: 13; font.weight: Font.Medium }
            Text { textFormat: Text.PlainText; visible: !!root.detail; text: root.detail; Layout.fillWidth: true; elide: Text.ElideMiddle; color: Design.Theme.secondary; font.pixelSize: 12 }
        }
        Text { textFormat: Text.PlainText; visible: !!root.badge; text: root.badge; color: root.badgeColor; font.pixelSize: 12 }
        Design.Icon { name: "right"; color: Design.Theme.secondary; implicitWidth: 14; implicitHeight: 14 }
    }
}
