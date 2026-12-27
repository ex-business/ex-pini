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
    background: Rectangle { radius: Design.Theme.messageRadius; color: root.checked ? Design.Theme.selected : root.hovered ? Design.Theme.hover : Design.Theme.surface; border.color: root.visualFocus ? Design.Theme.accent : Design.Theme.border }
    contentItem: RowLayout {
        anchors.fill: parent; anchors.margins: 12; spacing: 12
        Rectangle {
            implicitWidth: 38; implicitHeight: 38
            radius: 11; color: Design.Theme.messageSurface
            Design.Icon { anchors.centerIn: parent; name: root.iconName; color: Design.Theme.accent; width: 20; height: 20 }
        }
        ColumnLayout {
            Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 4
            Text { textFormat: Text.PlainText; text: root.title; Layout.fillWidth: true; elide: Text.ElideRight; color: Design.Theme.text; font.pixelSize: Design.Theme.sectionSize; font.weight: Font.DemiBold }
            Text { textFormat: Text.PlainText; visible: !!root.detail; text: root.detail; Layout.fillWidth: true; elide: Text.ElideMiddle; color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize }
        }
        Text { textFormat: Text.PlainText; visible: !!root.badge; text: root.badge; color: root.badgeColor; font.pixelSize: Design.Theme.captionSize }
        Design.Icon { name: "right"; color: Design.Theme.secondary; implicitWidth: 14; implicitHeight: 14 }
    }
}
