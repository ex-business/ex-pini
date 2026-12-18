pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ExAgent.App as Design

Rectangle {
    id: rail
    required property int unread
    signal expandRequested()
    signal searchRequested()
    signal inboxRequested()
    signal settingsRequested()
    implicitWidth: 64
    color: Design.Theme.sidebar
    Rectangle { anchors.right: parent.right; height: parent.height; width: 1; color: Design.Theme.border }
    ColumnLayout {
        anchors.horizontalCenter: parent.horizontalCenter
        y: 24
        spacing: 12
        Design.IconButton {
            navigationButton: true
            iconName: "sidebar"
            iconSize: 0
            tooltip: Design.UiText.get("展开导航")
            onClicked: rail.expandRequested()
            Design.BrandMark { anchors.centerIn: parent; navigationMark: true; width: 28; height: 28 }
        }
        Design.IconButton { navigationButton: true; iconName: "search"; tooltip: Design.UiText.get("搜索"); onClicked: rail.searchRequested() }
        Design.IconButton {
            navigationButton: true
            iconName: "bell"
            tooltip: Design.UiText.get("通知") + (rail.unread ? " · " + rail.unread : "")
            onClicked: rail.inboxRequested()
            Text {
                visible: rail.unread > 0
                anchors.left: parent.horizontalCenter; anchors.leftMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                text: rail.unread > 99 ? "99+" : rail.unread
                color: Design.Theme.accent; font.pixelSize: 11; font.weight: Font.Medium
            }
        }
        Design.IconButton { navigationButton: true; iconName: "settings"; tooltip: Design.UiText.get("设置"); onClicked: rail.settingsRequested() }
    }
}
