pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

ColumnLayout {
    id: root
    required property ChatController controller
    required property NotificationCenter center
    property var terminalRows: []
    property string projectId: ""
    property string failure: ""
    signal visit(var entry)
    signal backRequested()
    spacing: 16

    function begin() {
        feed.showGroups()
        feed.filter = 0
        projectId = ""
    }
    RowLayout {
        Layout.fillWidth: true
        ColumnLayout {
            Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 4
            Label { text: Design.UiText.get("通知"); font.pixelSize: 12; color: Design.Theme.secondary }
            Label {
                Layout.fillWidth: true
                text: feed.drillDown ? feed.selectedName + " · " + Design.UiText.get("通知消息流") : Design.UiText.get("通知 · 员工汇总")
                textFormat: Text.PlainText; elide: Text.ElideRight
                font.pixelSize: 18; font.weight: Font.Medium; color: Design.Theme.text
            }
        }
        Design.DialogAction {
            text: Design.UiText.get(feed.drillDown ? "返回员工汇总" : "返回工作台")
            quiet: true
            onClicked: feed.drillDown ? feed.showGroups() : root.backRequested()
        }
    }
    Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
    RowLayout {
        Layout.fillWidth: true
        Label {
            Layout.fillWidth: true; Layout.minimumWidth: 0
            text: Design.UiText.get(feed.drillDown ? "查看协作消息与运行结果，点击事项返回原会话处理。" : "选择员工查看通知，待参与事项在原会话处理。")
            color: Design.Theme.secondary; font.pixelSize: 13; wrapMode: Text.Wrap
        }
        Design.DialogSelect {
            id: projects
            Layout.preferredWidth: Math.min(196, root.width * 0.4)
            readonly property var choices: [{project:"",title:Design.UiText.get("全部项目")}].concat(root.controller.projects.rows.filter(p=>p.kind===ProjectNavigator.ProjectRow))
            model: choices; textRole: "title"
            currentIndex: choices.findIndex(p => p.project === root.projectId)
            Accessible.name: Design.UiText.get("通知项目筛选")
            onActivated: index => root.projectId = choices[index].project
        }
    }
    Label { visible: !!root.failure; Layout.fillWidth: true; text: root.failure; color: Design.Theme.warning; wrapMode: Text.Wrap }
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
