pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
import "TeamOverview.js" as Overview

// 工作台只整理导航与展示，配置、运行和授权继续归各自插件负责。
Control {
    id: root
    required property ChatController controller
    property int scope: 0 // 0全部团队，1当前项目。
    signal configurationRequested(string team)
    signal executionRequested()
    signal agentsRequested(var anchor)
    signal botsRequested()
    signal supervisionRequested()
    signal projectRequested(string project)
    readonly property var configuration: directory.data
    readonly property var projectRows: controller.projects.rows.filter(r => r.kind === ProjectNavigator.ProjectRow)
    readonly property var allTeams: Overview.build(configuration, projectRows)
    readonly property var scopedTeams: Overview.scoped(allTeams, scope, controller.currentProjectId)
    readonly property var teams: Overview.search(scopedTeams, scopeSearch.text)
    function refresh() { directory.reload() }
    function begin(projectOnly) { scope = projectOnly ? 1 : 0; scopeSearch.clear(); refresh() }
    TeamDirectory { id: directory; projects: root.controller.projects }
    onVisibleChanged: if (visible) refresh()
    ColumnLayout {
        x: Math.max(18, (root.width - 1100) / 2); y: 24
        width: Math.max(0, Math.min(1100, root.width - 36)); height: Math.max(0, root.height - 42); spacing: 18
        GridLayout {
            Layout.fillWidth: true; columns: root.width < 640 ? 1 : 2; columnSpacing: 18; rowSpacing: 12
            Design.WorkbenchPageHeader { Layout.fillWidth: true; heading: Design.UiText.get("团队") }
            Flow {
                Layout.alignment: root.width < 640 ? Qt.AlignLeft : Qt.AlignRight; spacing: 8
                Layout.preferredWidth: manageAction.implicitWidth + more.implicitWidth + spacing
                Layout.minimumWidth: 0; Layout.maximumWidth: Math.max(0, root.width - 36)
                Design.DialogAction { id: manageAction; primary: true; text: Design.UiText.get("管理团队"); onClicked: root.configurationRequested("") }
                Design.DialogAction { id: more; text: Design.UiText.get("更多工具"); quiet: true; onClicked: tools.popup(more, 0, more.height) }
            }
        }
        GridLayout {
            Layout.fillWidth: true; columns: root.width < 640 ? 1 : 2; columnSpacing: 18; rowSpacing: 10
            RowLayout {
                Layout.fillWidth: true; spacing: 6
                Design.SidebarModeButton { text: Design.UiText.get("全部团队"); checked: root.scope === 0; onClicked: root.scope = 0 }
                Design.SidebarModeButton { text: Design.UiText.get("当前项目团队"); checked: root.scope === 1; enabled: !!root.controller.currentProjectId && root.controller.currentProjectId !== "inbox"; onClicked: root.scope = 1 }
                Item { Layout.fillWidth: true }
            }
            Design.DialogInput { id: scopeSearch; Layout.fillWidth: true; Layout.preferredWidth: 250; maximumLength: 120; placeholderText: Design.UiText.get("搜索团队或项目"); Accessible.name: placeholderText }
        }
        Design.InterfaceLabel { visible: !!directory.error; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.error(directory.error); textFormat: Text.PlainText; color: Design.Theme.warning }
        ListView {
            id: teamList
            Layout.fillWidth: true; Layout.fillHeight: true
            clip: true; reuseItems: true; cacheBuffer: 400; spacing: 12
            boundsBehavior: Flickable.StopAtBounds
            model: root.teams
            ScrollBar.vertical: ScrollBar {}
            delegate: Design.TeamOverviewCard {
                required property var modelData
                width: ListView.view.width; team: modelData
                onConfigureRequested: root.configurationRequested(modelData.id)
                onProjectRequested: project => root.projectRequested(project)
            }
            header: Design.WorkbenchEmptyState {
                width: teamList.width
                height: visible ? implicitHeight : 0
                visible: root.teams.length === 0
                iconName: "team"
                heading: Design.UiText.get(scopeSearch.text.trim() ? "没有匹配的团队" : root.scope === 1 ? "当前项目尚未关联团队" : "从一个团队开始")
                description: Design.UiText.get(scopeSearch.text.trim() ? "尝试其他团队或项目名称。" : root.scope === 1 ? "查看全部团队，或在团队设置中关联当前项目。" : "先设置职位与成员，再关联项目和安排执行任务。")
                actionText: Design.UiText.get(scopeSearch.text.trim() ? "清除搜索" : root.scope === 1 ? "查看全部团队" : "管理团队")
                onActionRequested: { if(scopeSearch.text.trim())scopeSearch.clear(); else if(root.scope===1)root.scope=0; else root.configurationRequested("") }
            }
        }
    }
    Design.ContextMenu {
        id: tools
        Design.ContextMenuItem { text: Design.UiText.get("执行工作台"); onTriggered: root.executionRequested() }
        Design.ContextMenuItem { text: Design.UiText.get("Agent 执行工具"); onTriggered: root.agentsRequested(more) }
        Design.ContextMenuItem { text: Design.UiText.get("本机 Bot"); enabled: !!root.controller.bots; onTriggered: root.botsRequested() }
        Design.ContextMenuItem { text: Design.UiText.get("监督任务"); enabled: root.controller.projects.writable && !root.controller.previewMode; onTriggered: root.supervisionRequested() }
        MenuSeparator {}
        Design.ContextMenuItem { text: Design.UiText.get("刷新团队"); onTriggered: root.refresh() }
    }
}
