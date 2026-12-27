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
    // 历史事件保留其原始任务名称，不能把同一岗位的答疑都显示成主节点。
    readonly property var titles: new Map((record.resources?.tasks || []).map(t => [t.id,t.title]))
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
    spacing: 12
    ScrollBar.vertical: ScrollBar {}
    Design.InterfaceLabel {
        anchors.centerIn: parent
        visible: !root.count
        text: Design.UiText.get("暂无执行记录")
        color: Design.Theme.secondary
        font.pixelSize: Design.Theme.bodySize
    }
    delegate: ColumnLayout {
        id: entry
        required property int index
        required property string payload
        readonly property var modelData: JSON.parse(payload)
        readonly property string actor: root.actors[modelData.node] || ""
        readonly property int stateCode: modelData.state
        readonly property bool hasTask: !!modelData.task
        // 按事件实际日期分段，沿用账本顺序，跨日才重复显示日期。
        readonly property string day: Qt.formatDate(new Date(modelData.at), "yyyy-MM-dd")
        readonly property string previousTime: index > 0 ? root.record.history?.[index-1]?.at || "" : ""
        width: Math.max(0, ListView.view.width - 14)
        spacing: 5
        Design.InterfaceLabel {
            visible: !entry.previousTime || entry.day !== Qt.formatDate(new Date(entry.previousTime), "yyyy-MM-dd")
            Layout.bottomMargin: 7
            text: entry.day
            font.pixelSize: Design.Theme.captionSize
            font.weight: Font.DemiBold
            color: Design.Theme.secondary
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            Design.EmployeeIdentity {
                visible: !!entry.actor
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                name: entry.actor
                position: ""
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
                font.pixelSize: Design.Theme.bodySize
                font.weight: Font.Medium
                color: Design.Theme.text
                elide: Text.ElideRight
            }
            Design.InterfaceLabel {
                text: Qt.formatDateTime(new Date(entry.modelData.at), "hh:mm:ss")
                font.pixelSize: Design.Theme.captionSize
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
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                readonly property string job: root.titles.get(entry.modelData.task) || (entry.actor ? root.nodes[entry.modelData.node] : "") || ""
                text: Design.UiText.get(({1:"已创建任务", 2:"已发起人工审批", 4:"已完成", 5:"失败"})[entry.stateCode] || "执行记录")
                    + (job ? "  ·  " + job : "")
                font.pixelSize: Design.Theme.bodySize
                color: entry.stateCode === 5 ? Design.Theme.danger : Design.Theme.secondary
                wrapMode: Text.Wrap
            }
            Design.DialogAction {
                visible: root.taskLinks && entry.hasTask
                quiet: true
                text: Design.UiText.get(entry.stateCode === 4 ? "查看成果" : "查看任务")
                palette.windowText: Design.Theme.accent
                Accessible.name: Design.UiText.get("查看原任务与成果")
                onClicked: root.taskRequested(root.record.id, entry.modelData.task)
            }
        }
        Design.WorkflowDecision {
            Layout.fillWidth: true
            Layout.leftMargin: entry.actor ? 32 : 28
            compact: true
            record: root.record
            event: entry.modelData
        }
        Rectangle { Layout.fillWidth: true; Layout.topMargin: 6; implicitHeight: 1; color: Design.Theme.divider }
    }
}
