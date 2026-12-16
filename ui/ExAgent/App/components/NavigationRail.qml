pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ExAgent.App as Design

Rectangle {
    id: root
    signal projectRequested()
    signal teamRequested()
    signal workspaceRequested(var anchor)
    signal connectionsRequested(var anchor)
    signal settingsRequested(var anchor)
    signal jumpRequested()
    signal inboxRequested()
    property int unread: 0
    property int pendingCount: 0
    // 0项目、1团队工作台、2工作区菜单、3连接菜单；仅表示导航呈现，不改变业务状态。
    property int activeSection: 0
    implicitWidth: 76
    readonly property bool compact: height < 620
    color: Design.Theme.tokens.rail
    ColumnLayout {
        anchors.fill: parent; anchors.topMargin: 10; anchors.bottomMargin: 10; spacing: 4
        Design.BrandMark { navigationMark: true; Layout.alignment: Qt.AlignHCenter; Layout.preferredWidth: 34; Layout.preferredHeight: 34; Layout.bottomMargin: 8 }
        Design.NavigationRailButton { Layout.alignment: Qt.AlignHCenter; compact: root.compact; caption: Design.UiText.get("项目"); iconName: "folder"; hint: Design.UiText.get("项目工作台"); checked: root.activeSection === 0; onClicked: root.projectRequested() }
        Design.NavigationRailButton { Layout.alignment: Qt.AlignHCenter; compact: root.compact; caption: Design.UiText.get("搜索"); iconName: "search"; hint: Design.UiText.get("快速跳转项目资源"); onClicked: root.jumpRequested() }
        Design.NavigationRailButton { id: agents; Layout.alignment: Qt.AlignHCenter; compact: root.compact; caption: Design.UiText.get("团队"); iconName: "team"; hint: Design.UiText.get("团队工作台"); badgeCount: root.pendingCount; checked: root.activeSection === 1; onClicked: root.teamRequested() }
        Design.NavigationRailButton { id: workspace; Layout.alignment: Qt.AlignHCenter; compact: root.compact; caption: Design.UiText.get("工作区"); iconName: "workspace"; hint: Design.UiText.get("工作区工具"); checked: root.activeSection === 2; onClicked: root.workspaceRequested(workspace) }
        Design.NavigationRailButton { id: connections; Layout.alignment: Qt.AlignHCenter; compact: root.compact; caption: Design.UiText.get("连接"); iconName: "connections"; hint: Design.UiText.get("连接与共享"); checked: root.activeSection === 3; onClicked: root.connectionsRequested(connections) }
        Item { Layout.fillHeight: true }
        Design.NavigationRailButton { Layout.alignment: Qt.AlignHCenter; compact: root.compact; caption: Design.UiText.get("通知"); iconName: "bell"; badgeCount: root.unread; onClicked: root.inboxRequested() }
        Design.NavigationRailButton { id: settings; Layout.alignment: Qt.AlignHCenter; compact: root.compact; caption: Design.UiText.get("设置"); iconName: "settings"; onClicked: root.settingsRequested(settings) }
    }
}
