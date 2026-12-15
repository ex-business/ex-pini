pragma ComponentBehavior: Bound
import QtQuick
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
    required property real availableHeight
    readonly property var runtime: controller.teamRuntime
    readonly property string identity: projectId + "/" + requirementId + "/" + revision
    property var batch: ({})
    property bool expanded: false
    property bool usageVisible: false
    required property string goal
    required property string selectedTask
    signal goalRequested()
    readonly property bool compact: width < 480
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
    visible: !!batch.id
    function name(row) {
        return batch.employees?.find(e => e.member === row.member)?.name || ""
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
        if (list) list.positionViewAtBeginning()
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

    // 摘录只作会话背景，完整内容由已有需求阅读器承接。
    ItemDelegate {
        id: goalPreview
        visible: !!root.goal && !root.expanded && root.availableHeight >= 440
        Layout.alignment: Qt.AlignRight
        Layout.maximumWidth: root.width * 0.86
        Layout.bottomMargin: 16
        padding: 12
        Accessible.role: Accessible.Button
        Accessible.name: Design.UiText.get("项目目标") + " · " + excerpt.text
        contentItem: ColumnLayout {
            spacing: 4
            Label { text: Design.UiText.get("项目目标"); font.pixelSize: 12; color: Design.Theme.secondary }
            Label {
                id: excerpt
                Layout.fillWidth: true
                Layout.maximumWidth: Math.max(1, root.width * 0.86 - 24)
                text: root.goal.slice(0, 300).replace(/\s+/g, " ").trim() + (root.goal.length > 300 ? "…" : "")
                textFormat: Text.PlainText
                maximumLineCount: 2
                wrapMode: Text.Wrap
                elide: Text.ElideRight
                font.pixelSize: 13
                color: Design.Theme.text
            }
        }
        background: Rectangle {
            radius: Design.Theme.controlRadius
            color: goalPreview.hovered ? Design.Theme.hover : Design.Theme.sidebar
            border.color: goalPreview.visualFocus ? Design.Theme.accent : "transparent"
        }
        onClicked: root.goalRequested()
    }
    RowLayout {
        Layout.fillWidth: true
        spacing: 8
        Rectangle {
            implicitWidth: 28; implicitHeight: 28; radius: 14
            color: Design.Theme.selected
            Design.Icon { anchors.centerIn: parent; name: "team"; color: Design.Theme.accent }
        }
        Label {
            text: Design.UiText.get(root.batch.state === 4 ? "团队交付" : "团队动态")
            font.pixelSize: 14; font.weight: Font.Medium; color: Design.Theme.text
        }
        Label {
            Layout.fillWidth: true; Layout.minimumWidth: 0
            text: root.phase; elide: Text.ElideRight
            font.pixelSize: 12; color: root.gates.length || root.attention ? Design.Theme.accent : Design.Theme.secondary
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
    }
    Label {
        Layout.fillWidth: true; Layout.leftMargin: 36
        text: root.summary; textFormat: Text.PlainText
        maximumLineCount: 2; wrapMode: Text.Wrap; elide: Text.ElideRight
        color: Design.Theme.text; font.pixelSize: 14
    }
    RowLayout {
        Layout.fillWidth: true; Layout.leftMargin: 24
        spacing: 0
        Design.DialogAction {
            quiet: true
            text: Design.UiText.get(root.expanded ? "收起分工" : "查看分工")
            onClicked: root.expanded = !root.expanded
        }
        Design.DialogAction {
            quiet: true
            visible: root.expanded
            text: Design.UiText.get(root.usageVisible ? "收起用量" : "执行与用量")
            onClicked: root.usageVisible = !root.usageVisible
        }
        Design.DialogAction { quiet:true; text:Design.UiText.get("查看流程"); onClicked:root.flowRequested(root.batch.id) }
        Item { Layout.fillWidth: true }
    }
    ListView {
        id: list
        visible: root.expanded
        Layout.fillWidth: true
        Layout.leftMargin: root.compact ? 0 : 36
        readonly property int rowHeight: root.compact || root.usageVisible ? 54 : 42
        Layout.preferredHeight: Math.min(contentHeight, rowHeight * Math.max(1,Math.floor((root.availableHeight - 318) / rowHeight)))
        clip: true
        model: root.expanded ? root.gates.concat(root.rows) : []
        ScrollBar.vertical: ScrollBar {}
        delegate: RowLayout {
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
                Layout.preferredHeight: list.rowHeight - 2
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
                    ColumnLayout {
                        Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 2
                        Label {
                            Layout.fillWidth: true; Layout.minimumWidth: 0
                            text: [line.person,line.title].filter(Boolean).join("   ")
                            color: Design.Theme.text; font.pixelSize: 13; textFormat: Text.PlainText; elide: Text.ElideRight
                        }
                        Label {
                            Layout.fillWidth: true; visible: root.compact || root.usageVisible
                            text: [line.stateText,line.usage].filter(Boolean).join(" · ")
                            color: Design.Theme.secondary; font.pixelSize: 12; elide: Text.ElideRight
                        }
                    }
                    Label {
                        visible: !root.compact && !root.usageVisible
                        text: line.stateText; font.pixelSize: 12
                        color: line.gate || line.modelData.signal ? Design.Theme.accent : Design.Theme.secondary
                    }
                }
                onClicked: line.gate ? root.participationRequested(root.batch.id,line.modelData.id) : root.inspect(line.modelData.id,false)
            }
            Design.DialogAction {
                visible: line.modelData.report === 1
                quiet: true
                text: Design.UiText.get("查看成果")
                onClicked: root.inspect(line.modelData.id,true)
            }
        }
    }
    Label {
        visible: root.expanded && root.usageVisible
        Layout.fillWidth: true; Layout.leftMargin: 36
        color: Design.Theme.secondary; font.pixelSize: 12; elide: Text.ElideRight
        text: {
            const seconds = Math.round((Date.parse(root.batch.updatedAt)-Date.parse(root.batch.createdAt))/1000)
            const time = !root.live && seconds >= 0 ? Design.UiText.format("耗时 %1 秒",[seconds]) : ""
            const usage = root.batch.runs && !root.batch.missing ? root.batch.tokens + " tokens" : Design.UiText.get("用量不完整")
            return [time,usage].filter(Boolean).join(" · ")
        }
    }
    Label {
        Layout.fillWidth: true
        visible: !!root.failure
        text: Design.UiText.error(root.failure)
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Design.Theme.warning
    }

}
