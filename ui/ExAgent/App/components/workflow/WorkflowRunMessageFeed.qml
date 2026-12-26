pragma ComponentBehavior: Bound
import QtQuick
import "WorkflowGraph.js" as Graph
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 每行对应一次真实事件。循环和并行可能重复经过同一节点，按写入顺序展示，不按节点去重。
ListView {
    id: root
    required property var record
    property var employees: []
    // 只从当前项目的可见员工目录读取名称，旧节点无法定位员工时仍显示阶段。
    readonly property var actors: {
        const names = new Map(employees.map(e => [e.id, e.name]))
        const result = Object.create(null)
        for (const node of record.graph?.nodes || []) {
            const actor = Graph.assignedMember(record, node)
            if (node.kind === 1 && names.has(actor)) result[node.id] = names.get(actor)
        }
        return result
    }
    property bool taskLinks: true
    signal taskRequested(string runId, string task)
    readonly property var nodes: {
        const index = Object.create(null)
        for (const node of record.graph?.nodes || [])
            index[node.id] = node.name
        return index
    }
    // 计时刷新不重建委托。只追加新事件，用户回看时保持当前锚点。
    property string batch: ""
    function syncEvents() {
        const next = record.history || []
        const fresh = batch !== (record.id || "")
        const follow = fresh || !events.count || atYEnd
        const changedLength = next.length !== events.count
        batch = record.id || ""
        if (fresh) events.clear()
        while (events.count > next.length) events.remove(events.count - 1)
        for (let i = 0; i < next.length; ++i) {
            const raw = JSON.stringify(next[i])
            if (i >= events.count) events.append({payload: raw})
            else if (events.get(i).payload !== raw) events.setProperty(i, "payload", raw)
        }
        if (follow && !fresh && changedLength) scrollLatest()
        if (fresh) positionViewAtBeginning()
    }
    function scrollLatest() { if (!moving) positionViewAtEnd() }
    Component.onCompleted: syncEvents()
    onRecordChanged: Qt.callLater(syncEvents)
    model: ListModel { id: events }
    clip: true
    reuseItems: true
    spacing: 16
    ScrollBar.vertical: ScrollBar {}
    Design.InterfaceLabel {
        anchors.centerIn: parent
        visible: !root.count
        text: Design.UiText.get("暂无执行记录")
        color: Design.Theme.secondary
        font.pixelSize: 13
    }
    delegate: ColumnLayout {
        id: entry
        required property string payload
        readonly property var modelData: JSON.parse(payload)
        readonly property string actor: root.actors[modelData.node] || ""
        readonly property int stateCode: modelData.state
        readonly property bool hasTask: !!modelData.task
        width: ListView.view.width - 16
        spacing: 8
        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            Design.EmployeeIdentity {
                visible: !!entry.actor
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                name: entry.actor
                position: root.nodes[entry.modelData.node] || ""
                inlineRole: true
            }
            Design.Icon {
                visible: !entry.actor
                name: entry.stateCode === 5 ? "close" : entry.stateCode === 4 ? "check"
                      : entry.stateCode === 2 ? "clock" : "activity"
                implicitWidth: 16
                implicitHeight: 16
                color: entry.stateCode === 5 ? Design.Theme.danger : Design.Theme.accent
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: !entry.actor
                text: root.nodes[entry.modelData.node] || Design.UiText.get("流程控制")
                textFormat: Text.PlainText
                font.pixelSize: 13
                font.weight: Font.Medium
                color: Design.Theme.text
                elide: Text.ElideRight
            }
            Design.InterfaceLabel {
                text: Qt.formatDateTime(new Date(entry.modelData.at), "yyyy-MM-dd hh:mm:ss")
                font.pixelSize: 12
                color: Design.Theme.secondary
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: entry.actor ? 32 : 28
            spacing: 8
            Design.InterfaceLabel {
                Layout.fillWidth: true
                // 历史事件描述发生过的动作，不能把早先的派发误报成仍在运行。
                text: Design.UiText.get(({1:"已创建任务", 2:"已发起人工审批", 4:"已完成", 5:"失败"})[entry.stateCode] || "执行记录")
                font.pixelSize: 13
                color: entry.stateCode === 5 ? Design.Theme.danger : Design.Theme.secondary
                wrapMode: Text.Wrap
            }
            Design.DialogAction {
                visible: root.taskLinks && entry.hasTask
                quiet: true
                text: Design.UiText.get("查看原任务与成果")
                onClicked: root.taskRequested(root.record.id, entry.modelData.task)
            }
        }
        Design.WorkflowDecision {
            Layout.fillWidth: true
            Layout.leftMargin: entry.actor ? 32 : 28
            record: root.record
            event: entry.modelData
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
    }
}
