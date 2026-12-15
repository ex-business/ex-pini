pragma ComponentBehavior: Bound
import QtQuick
import "WorkflowGraph.js" as Graph
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 需求主会话内的实时摘要。任务正文和执行消息只在显式打开时读取。
ColumnLayout {
    id: root
    required property var controller
    required property string projectId
    required property string requirementId
    required property int revision
    required property bool observing
    readonly property var runtime: controller.teamRuntime
    readonly property string identity: projectId + "/" + requirementId + "/" + revision
    property var batch: ({})
    readonly property string sourceLabel: Graph.batchLabel(batch.id,revision,Design.UiText.format)
    property bool expanded: false
    property bool usageVisible: false
    required property string goal
    required property string selectedTask
    signal goalRequested()
    readonly property int reportCount: rows.filter(t => t.report === 1).length
    readonly property string phase: Design.UiText.get(gates.length ? "待审批" :
        batch.state === 4 && batch.approvedCount > 0 ? "人工审批已通过" :
        ({1:"执行中",2:"已暂停",4:"已完成",5:"失败",6:"已取消",7:"待核对"})[batch.state] || "")
    readonly property string summary: gates.length ? gates[0].name :
        batch.state === 4 ? Design.UiText.format("团队已完成 %1 项任务，整理了 %2 份成果。",[rows.length,reportCount]) :
        focusTask ? [name(focusTask),focusTask.title,status(focusTask)].filter(Boolean).join(" · ") :
        batch.detail || Design.UiText.format("%1 份成果 · %2 项任务",[reportCount,rows.length])
    onExpandedChanged: if (!expanded) usageVisible = false
    property string failure: ""
    readonly property var rows: batch.tasks || []
    readonly property var gates: batch.gates || []
    readonly property var attention: rows.find(t => t.signal === 1) || rows.find(t => t.state === 7 || t.state === 5 || t.state === 8)
    readonly property var active: attention || rows.find(t => [2,3].includes(t.state)) || rows.find(t => t.state === 1)
    readonly property var focusTask: gates.length ? null : active
    readonly property bool live: [1,2,7].includes(batch.state)
    signal conversationRequested(string session, string task, var anchor)
    signal documentRequested(string member, string task, string digest)
    signal flowRequested(string run)
    signal participationRequested(string run, string token)
    spacing: 4
    // 只有无聊天历史且已完成的交付才随目标展示摘要。审批、异常始终固定可见。
    readonly property bool inlineSummary: !!goal && batch.state === 4 && !gates.length && !attention && !focusTask && !failure
    visible: !!batch.id
    function name(row) {
        return batch.employees?.find(e => e.member === row.member)?.name || ""
    }
    // 仅省略与真实职位一致的尾部标注，不改变任务归属和原始名称。
    readonly property var people: observing && batch.id ? runtime.employeeOverview(projectId,"") : []
    function role(row) {
        return people.find(p => p.id === row.member)?.position || ""
    }
    function taskLabel(row) {
        const suffix = "（" + role(row) + "）"
        return suffix.length > 2 && row.title.endsWith(suffix) && row.title.length > suffix.length
            ? row.title.slice(0,-suffix.length).trim() : row.title
    }
    function status(row) {
        const alert = ({1:"等待工具审批",2:"重复操作",3:"重复循环",4:"长时间无响应"})[row.signal]
        return Design.UiText.get(alert || ["待确认","排队中","启动中","执行中","已完成","失败","已取消","待核对","受阻"][row.state] || "待核对")
    }
    function refresh() {
        if (!observing || !projectId || !requirementId || revision < 1) return
        const next = runtime.conversationDelivery(projectId,requirementId,revision)
        if (JSON.stringify(next) !== JSON.stringify(batch)) batch = next
    }
    function reset() {
        batch = ({}); expanded = false; failure = ""
        Qt.callLater(refresh)
    }
    function inspect(task, read) {
        failure = ""
        if (!rows.some(t => t.id === task && t.hasRun === 1)) {
            flowRequested(batch.id)
            return
        }
        const item = runtime.workflowGraphTaskDetails(batch.id, task)
        if (item.error) { failure = item.error; return }
        if (read) {
            if (!item.document?.digest || !item.task?.memberId) { failure = "成果当前不可读"; return }
            documentRequested(item.task.memberId, task, item.document.digest)
            return
        }
        if (item.conversationError || !item.session) { failure = item.conversationError || "原会话当前不可用"; return }
        const first = item.conversation?.items?.[0]
        const anchor = first?.id && Number.isInteger(first.position)
            ? {session:item.session,message:first.id,position:first.position} : null
        conversationRequested(item.session, task, anchor)
    }
    onIdentityChanged: reset()
    onObservingChanged: if (observing) Qt.callLater(refresh)
    Component.onCompleted: refresh()
    Connections {
        target: root.runtime
        function onChanged() { if (root.observing && !update.running) update.start() }
    }
    // 审批到达不一定改变任务状态，只在本页有活跃执行时检查。
    Timer { id: update; interval: 150; onTriggered: root.refresh() }
    Timer { running: root.observing && root.live; interval: 2500; repeat: true; onTriggered: root.refresh() }

    RowLayout {
        Layout.fillWidth: true
        spacing: 8
        Design.Icon { name: "team"; color: Design.Theme.accent; implicitWidth: 20; implicitHeight: 20 }
        Label {
            Layout.fillWidth: true; Layout.minimumWidth: 0
            text: [root.phase,root.gates.length > 0 || root.focusTask || root.batch.state !== 4
                   ? root.summary : Design.UiText.format("%1 份成果 · %2 项任务",[root.reportCount,root.rows.length])].filter(Boolean).join("  ·  ")
            textFormat: Text.PlainText; elide: Text.ElideRight
            font.pixelSize: 12
            color: root.gates.length || root.attention ? Design.Theme.accent : Design.Theme.secondary
            ToolTip.visible: hover.hovered
            ToolTip.text: root.summary.replace(/&/g,"&amp;").replace(/</g,"&lt;")
            HoverHandler { id: hover }
        }
        Design.DialogAction {
            visible: root.gates.length > 0 || !!root.attention
            primary: true
            text: Design.UiText.get(root.gates.length ? "在会话中处理" : "查看任务")
            onClicked: {
                if (root.gates.length) root.participationRequested(root.batch.id,root.gates[0].id)
                else if (root.attention) root.inspect(root.attention.id,false)
            }
        }
        Design.DialogAction {
            quiet: true
            text: Design.UiText.get(root.expanded ? "收起分工" : "查看分工")
            onClicked: root.expanded = !root.expanded
        }
    }
    // 分工与用量只在侧栏实例化，避免把任务表和消息流叠在同一个滚动容器里。
    readonly property Component assignments: Component {
        Pane {
            padding: width < 400 ? 12 : 24
            background: Rectangle {
                color: Design.Theme.background
                Rectangle { width: 1; height: parent.height; color: Design.Theme.border }
            }
            contentItem: ColumnLayout {
                spacing: 12
                RowLayout {
                    Layout.fillWidth: true
                    Label {
                        Layout.fillWidth: true; text: Design.UiText.get("团队分工")
                        font.pixelSize: 16; font.weight: Font.Medium; color: Design.Theme.text
                    }
                    Design.IconButton { iconName: "close"; tooltip: Design.UiText.get("收起分工"); onClicked: root.expanded = false }
                }
                Label {
                    Layout.fillWidth: true; text: root.summary; textFormat: Text.PlainText
                    wrapMode: Text.Wrap; elide: Text.ElideRight; maximumLineCount: 3
                    color: Design.Theme.secondary; font.pixelSize: 13
                }
                ListView {
                    id: list
                    Layout.fillWidth: true
                    Layout.fillHeight: true; Layout.minimumHeight: 0
                    readonly property int rowHeight: 88
                    clip: true
                    model: root.gates.concat(root.rows)
                    ScrollBar.vertical: ScrollBar {}
                    delegate: ColumnLayout {
                        id: line
                        required property var modelData
                        readonly property bool gate: modelData.state === undefined
                        readonly property string person: gate ? "" : root.name(modelData)
                        readonly property string title: gate ? modelData.name : modelData.title
                        readonly property string stateText: gate ? Design.UiText.get("在会话中处理") : root.status(modelData)
                        readonly property string usage: !gate && root.usageVisible ? (modelData.runs && !modelData.missing ? modelData.tokens + " tokens" : Design.UiText.get("用量不完整")) : ""
                        width: list.width - 8
                        height: list.rowHeight
                        spacing: 2
                        ItemDelegate {
                            id: employee
                            Layout.fillWidth: true; Layout.minimumWidth: 0
                            Layout.preferredHeight: 40
                            enabled: line.gate || line.modelData.hasRun === 1
                            padding: 6
                            Accessible.role: Accessible.Button
                            Accessible.name: [line.person,line.title,line.stateText,line.usage].filter(Boolean).join(" · ")
                            ToolTip.visible: hovered
                            ToolTip.delay: 500
                            ToolTip.text: line.gate ? line.stateText : Design.UiText.get("打开员工会话") + " · " + line.title.replace(/&/g,"&amp;").replace(/</g,"&lt;")
                            background: Rectangle {
                                radius: Design.Theme.controlRadius
                                color: line.modelData.id === root.selectedTask ? Design.Theme.selected : employee.hovered ? Design.Theme.hover : "transparent"
                                border.color: employee.visualFocus ? Design.Theme.accent : "transparent"
                            }
                            contentItem: RowLayout {
                                spacing: 10
                                Rectangle {
                                    implicitWidth: 26; implicitHeight: 26; radius: 13; color: Design.Theme.surface
                                    Label { anchors.centerIn: parent; text: line.person.slice(0,1); font.pixelSize: 12; color: Design.Theme.text }
                                    Design.Icon { visible: !line.person; anchors.centerIn: parent; name: line.gate ? "approval" : "agent" }
                                }
                                Label {
                                    Layout.fillWidth: true; Layout.minimumWidth: 0
                                    text: line.gate ? line.title : [line.person,root.role(line.modelData)].filter(Boolean).join("    ") || line.title
                                    textFormat: Text.PlainText; elide: Text.ElideRight
                                    font.pixelSize: 13; font.weight: Font.Medium; color: Design.Theme.text
                                }
                                Label {
                                    text: [line.stateText,line.usage].filter(Boolean).join(" · ")
                                    font.pixelSize: 12
                                    color: line.gate || line.modelData.signal ? Design.Theme.accent : Design.Theme.secondary
                                }
                            }
                            onClicked: line.gate ? root.participationRequested(root.batch.id,line.modelData.id) : root.inspect(line.modelData.id,false)
                        }
                        ItemDelegate {
                            id: fileLink
                            Layout.fillWidth: true; Layout.minimumWidth: 0; Layout.leftMargin: 34
                            Layout.preferredHeight: 36
                            padding: 6
                            visible: !line.gate
                            enabled: line.modelData.report === 1
                            Accessible.role: Accessible.Button
                            Accessible.name: [enabled ? Design.UiText.get("查看成果") : "",line.title].filter(Boolean).join(" · ")
                            background: Rectangle {
                                color: fileLink.hovered || fileLink.visualFocus ? Design.Theme.hover : "transparent"
                                radius: Design.Theme.controlRadius
                            }
                            contentItem: RowLayout {
                                spacing: 8
                                Design.Icon { visible: fileLink.enabled; name: "file" }
                                Label {
                                    Layout.fillWidth: true; Layout.minimumWidth: 0
                                    text: line.gate ? "" : root.taskLabel(line.modelData)
                                    textFormat: Text.PlainText; elide: Text.ElideRight
                                    font.pixelSize: 13; color: fileLink.enabled ? Design.Theme.accent : Design.Theme.secondary
                                }
                                Design.Icon { visible: fileLink.enabled; name: "right" }
                            }
                            onClicked: root.inspect(line.modelData.id,true)
                        }
                        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
                    }
                }
                Label {
                    visible: root.expanded && root.usageVisible
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    color: Design.Theme.secondary; font.pixelSize: 12; elide: Text.ElideRight
                    text: {
                        const seconds = Math.round((Date.parse(root.batch.updatedAt)-Date.parse(root.batch.createdAt))/1000)
                        const time = !root.live && seconds >= 0 ? Design.UiText.format("耗时 %1 秒",[seconds]) : ""
                        const usage = root.batch.runs && !root.batch.missing ? root.batch.tokens + " tokens" : Design.UiText.get("用量不完整")
                        return [time,usage].filter(Boolean).join(" · ")
                    }
                }
                Label {
                    visible: !!root.failure; text: Design.UiText.error(root.failure)
                    Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                    color: Design.Theme.warning
                }
                RowLayout {
                    Layout.fillWidth: true
                    Design.DialogAction {
                        quiet: true
                        text: Design.UiText.get(root.usageVisible ? "收起用量" : "执行与用量")
                        onClicked: root.usageVisible = !root.usageVisible
                    }
                    Item { Layout.fillWidth: true }
                    Design.DialogAction { quiet:true; text:Design.UiText.get("查看流程"); onClicked:root.flowRequested(root.batch.id) }
                }
            }
        }
    }
    Label {
        Layout.fillWidth: true
        visible: !!root.failure && !root.expanded
        text: Design.UiText.error(root.failure)
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Design.Theme.warning
    }

}
