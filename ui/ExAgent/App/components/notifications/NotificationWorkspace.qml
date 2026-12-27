pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

Pane {
    id: root
    required property QtObject controller
    required property NotificationCenter center
    property var terminalRows: []
    property string projectId: ""
    property string failure: ""
    signal visit(var entry)
    signal backRequested()
    // 宽屏作为伴随侧栏，窄屏独占聊天区，原会话实例保持挂载。
    readonly property bool fullPage: parent.width < 1024
    readonly property real inset: visible && !fullPage ? width : 0
    width: fullPage ? parent.width : 344
    padding: 16
    background: Rectangle {
        color: Design.Theme.sidebar
        Rectangle { width: 1; height: parent.height; color: Design.Theme.divider }
    }
    function begin() {
        feed.showGroups()
        feed.filter = 0
        projectId = ""
    }
    contentItem: ColumnLayout {
        spacing: 12
        Design.WindowHeadingRow {
            promote: root.fullPage
            notifications: true
            Layout.fillWidth: true
            spacing: 8
            Design.IconButton {
                visible: feed.drillDown
                iconName: "back"; tooltip: Design.UiText.get("返回员工汇总")
                onClicked: feed.showGroups()
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true; Layout.minimumWidth: 0
                text: feed.drillDown ? feed.selectedName : Design.UiText.get("通知")
                textFormat: Text.PlainText; elide: Text.ElideRight
                font.pixelSize: Design.Theme.sectionSize; font.weight: Font.Medium; color: Design.Theme.text
            }
            Design.DialogSelect {
                id: projects
                Layout.preferredWidth: Math.min(132, root.width * 0.38)
                readonly property var choices: [{project:"",title:Design.UiText.get("全部项目")}].concat(root.controller.projects.rows.filter(p=>p.kind===ProjectNavigator.ProjectRow))
                model: choices; textRole: "title"
                currentIndex: choices.findIndex(p => p.project === root.projectId)
                Accessible.name: Design.UiText.get("通知项目筛选")
                onActivated: index => root.projectId = choices[index].project
            }
            Design.IconButton {
                iconName: "close"; tooltip: Design.UiText.get("关闭通知")
                onClicked: root.backRequested()
            }
        }
        Design.InterfaceLabel { visible: !!root.failure; Layout.fillWidth: true; text: root.failure; color: Design.Theme.warning; wrapMode: Text.Wrap }
        Design.NotificationFeed {
            id: feed
            Layout.fillWidth: true; Layout.fillHeight: true
            terminalRows: root.terminalRows
            controller: root.controller; center: root.center; projectId: root.projectId
            grouped: true
            writable: root.controller.projects.writable
            onVisit: entry => root.visit(entry)
        }
    }
}
