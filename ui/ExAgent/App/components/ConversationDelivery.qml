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

    RowLayout {
        Layout.fillWidth: true
        spacing: 4
        Design.ConversationRelatedItem {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            emphasized: !!root.attention || root.gates.length > 0
            text: Design.UiText.get(root.batch.state === 4 ? "团队交付" : "团队动态") + "   "
                  + Design.UiText.get(root.gates.length ? "待审批" : root.batch.state === 4 && root.batch.approvedCount > 0 ? "人工审批已通过" : ({1:"执行中",2:"已暂停",4:"已完成",5:"失败",6:"已取消",7:"待核对"})[root.batch.state] || "")
            caption: root.focusTask ? [root.name(root.active),root.active.title,root.status(root.active)].filter(Boolean).join(" · ")
                    : root.gates.length ? root.gates[0].name
                    : root.batch.detail && root.batch.state !== 4 ? root.batch.detail
                    : Design.UiText.format("%1 份成果 · %2 项任务",[root.rows.filter(t=>t.report===1).length,root.rows.length])
            onClicked: root.expanded = !root.expanded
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
            text: Design.UiText.get(root.expanded ? "收起" : "展开")
            onClicked: root.expanded = !root.expanded
        }
    }
    ListView {
        id: list
        visible: root.expanded
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(contentHeight, 64 * Math.max(1, Math.floor(root.availableHeight * 0.4 / 64)))
        clip: true
        model: root.expanded ? root.gates.concat(root.rows) : []
        ScrollBar.vertical: ScrollBar {}
        delegate: RowLayout {
            id: line
            required property var modelData
            readonly property bool gate: modelData.state === undefined
            width: list.width - 10
            height: 64
            spacing: 4
            Design.ConversationRelatedItem {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                enabled: line.gate || line.modelData.hasRun === 1
                text: line.gate ? line.modelData.name : line.modelData.title
                emphasized: line.gate || !!line.modelData.signal
                caption: line.gate ? Design.UiText.get("在会话中处理") :
                    [root.name(line.modelData),root.status(line.modelData),
                     line.modelData.runs && !line.modelData.missing ? line.modelData.tokens + " tokens" : ""].filter(Boolean).join(" · ")
                onClicked: line.gate ? root.participationRequested(root.batch.id,line.modelData.id)
                                     : root.inspect(line.modelData.id,false)
            }
            Design.DialogAction {
                visible: line.modelData.report === 1
                text: Design.UiText.get("查看成果")
                onClicked: root.inspect(line.modelData.id,true)
            }
        }
    }
    RowLayout {
        visible: root.expanded
        Layout.fillWidth: true
        Label {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            elide: Text.ElideRight
            color: Design.Theme.secondary
            font.pixelSize: 12
            text: {
                const seconds = Math.round((Date.parse(root.batch.updatedAt)-Date.parse(root.batch.createdAt))/1000)
                const time = !root.live && seconds >= 0 ? Design.UiText.format("耗时 %1 秒",[seconds]) : ""
                const usage = root.batch.runs && !root.batch.missing ? root.batch.tokens + " tokens" : Design.UiText.get("用量不完整")
                return [time,usage].filter(Boolean).join(" · ")
            }
        }
        Design.DialogAction { quiet:true; text:Design.UiText.get("查看流程"); onClicked:root.flowRequested(root.batch.id) }
    }
    Label {
        Layout.fillWidth: true
        visible: !!root.failure
        text: Design.UiText.error(root.failure)
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Design.Theme.warning
    }
    Rectangle { Layout.fillWidth:true; implicitHeight:1; color:Design.Theme.border }
}
