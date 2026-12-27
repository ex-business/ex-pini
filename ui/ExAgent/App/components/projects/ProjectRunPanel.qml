pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "WorkflowGraph.js" as Graph

// 运行批次与人工创建的交付版本生命周期独立。只读取选中批次的冻结图，不自动创建版本。
ColumnLayout {
    id: panel
    required property var controller
    readonly property var runtime: controller.teamRuntime
    readonly property string project: controller.currentProjectId
    property var runs: []
    property var record: ({})
    property var people: []
    property bool versions: false
    readonly property bool showing: !!record.id && !versions
    signal executionRequested(string run, string task)
    signal overviewRequested()
    spacing: 20
    function selectRun(id) {
        const next = runtime.workflowGraphRunDetails(id)
        const value = next.project === project && next.id === id ? next : ({})
        if (JSON.stringify(value)!==JSON.stringify(record)) record = value
    }
    function refresh() {
        if (!visible || !project || !runtime) return
        const next = runtime.workflowGraphRuns(project).sort(Graph.compareRuns)
        if (JSON.stringify(next) !== JSON.stringify(runs)) runs = next
        if (!next.length) { record = ({}); return }
        const members = runtime.employeeOverview(project,"")
        if (JSON.stringify(members)!==JSON.stringify(people)) people = members
        selectRun(next.some(r => r.id === record.id) ? record.id : next[0].id)
    }
    onProjectChanged: { record = ({}); runs = []; versions = false; Qt.callLater(refresh) }
    onVisibleChanged: if (visible) Qt.callLater(refresh)
    Component.onCompleted: Qt.callLater(refresh)
    Connections {
        target: panel.runtime
        function onChanged() { if (panel.visible && !debounce.running) debounce.start() }
    }
    Timer { id: debounce; interval: 180; onTriggered: panel.refresh() }
    RowLayout {
        Layout.fillWidth: true
        Design.InterfaceLabel {
            Layout.fillWidth: true; Layout.minimumWidth: 0
            font.pixelSize: Design.Theme.pageTitleSize; font.weight: Font.Medium; color: Design.Theme.text
            text: Design.UiText.get(panel.showing ? "流程运行" : "交付版本")
        }
        Design.DialogAction {
            visible: !!panel.record.id
            text: Design.UiText.get(panel.versions ? "流程运行" : "交付版本")
            onClicked: panel.versions = !panel.versions
        }
    }
    Design.DialogSelect {
        visible: panel.showing && panel.runs.length > 1
        Layout.fillWidth: true
        Accessible.name: Design.UiText.get("选择运行批次")
        model: panel.runs.map(r => "v" + r.version + " · " + Design.UiText.get(Graph.runLabel(r)) + " · " + Graph.headline(r.goal) + " · " + Qt.formatDateTime(new Date(r.createdAt),"yyyy-MM-dd hh:mm:ss"))
        currentIndex: panel.runs.findIndex(r => r.id === panel.record.id)
        onActivated: i => { if (panel.runs[i]) panel.selectRun(panel.runs[i].id) }
    }
    Design.ProjectEntryCard {
        visible: panel.showing
        Layout.fillWidth: true; Layout.minimumWidth: 0
        implicitHeight: 80
        title: Graph.headline(panel.record.goal) || panel.record.graph?.name || Design.UiText.get("流程运行")
        detail: [Design.UiText.format("流程 v%1",[panel.record.version || ""]),Graph.runDetail(panel.record,Design.UiText.get),
            panel.record.updatedAt ? Qt.formatDateTime(new Date(panel.record.updatedAt),"yyyy-MM-dd hh:mm") : ""].filter(Boolean).join(" · ")
        badge: Design.UiText.get(Graph.runLabel(panel.record))
        badgeColor: Graph.outcomeColor(panel.record,Design.Theme)
        iconName: "workflow"
        onClicked: panel.executionRequested(panel.record.id,"")
    }
    RowLayout {
        visible: panel.showing
        Layout.fillWidth: true
        Design.InterfaceLabel { Layout.fillWidth: true; text: Design.UiText.get("执行进度"); font.pixelSize: Design.Theme.sectionSize; font.weight: Font.Medium; color: Design.Theme.text }
        Design.DialogAction { text: Design.UiText.get("查看流程图"); onClicked: panel.overviewRequested() }
    }
    ColumnLayout {
        visible: panel.showing
        Layout.fillWidth: true; spacing: 0
        Repeater {
            model: panel.showing ? Graph.progressRecords(panel.record,panel.people,s => Design.UiText.get(s)) : []
            delegate: ItemDelegate {
                id: step
                required property var modelData
                required property int index
                readonly property bool stacked: width < 520
                readonly property color statusColor: Graph.progressColor(modelData, Design.Theme)
                Layout.fillWidth: true; Layout.minimumWidth: 0
                implicitHeight: 67; padding: 8
                Accessible.role: Accessible.Button
                Accessible.name: [modelData.title,modelData.employee,Design.UiText.get(modelData.status)].join(" · ")
                onClicked: panel.executionRequested(panel.record.id,modelData.task)
                background: Rectangle {
                    radius: Design.Theme.controlRadius; color: step.hovered || step.visualFocus ? Design.Theme.hover : "transparent"
                    Rectangle { anchors.bottom: parent.bottom; x: 40; width: Math.max(0,parent.width-40); height: 1; color: Design.Theme.border }
                }
                contentItem: RowLayout {
                    spacing: 16
                    Rectangle {
                        implicitWidth: 20; implicitHeight: 20; radius: 10; color: Qt.alpha(step.statusColor, 0.1)
                        Design.InterfaceLabel { anchors.centerIn: parent; text: step.modelData.state===4 ? "✓" : step.index+1; font.pixelSize: Design.Theme.captionSize; color: step.statusColor }
                    }
                    GridLayout {
                        Layout.fillWidth: true; Layout.minimumWidth: 0; columns: step.stacked ? 1 : 2
                        Design.InterfaceLabel { Layout.fillWidth:true; Layout.minimumWidth:0; Layout.preferredWidth:180; text:step.modelData.title; textFormat:Text.PlainText; elide:Text.ElideRight; font.pixelSize:Design.Theme.bodySize; font.weight:Font.Medium; color:Design.Theme.text }
                        Design.InterfaceLabel { Layout.fillWidth:true; Layout.minimumWidth:0; Layout.preferredWidth:320; text:step.modelData.employee; textFormat:Text.PlainText; elide:Text.ElideRight; font.pixelSize:Design.Theme.bodySize; color:Design.Theme.secondary }
                    }
                    Design.InterfaceLabel { text: Design.UiText.get(step.modelData.status); font.pixelSize:Design.Theme.captionSize; color: step.statusColor }
                    Design.Icon { name: "right" }
                }
            }
        }
    }
}
