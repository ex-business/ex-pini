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
    property bool followThread: false
    property bool showingProgress: false
    signal progressRequested()
    signal filesRequested()
    readonly property bool waitingEvidence: batch.state === 1 && batch.waitingReason === 1 && !!batch.waitingTask
    readonly property bool canResumeEvidence: waitingEvidence && (observing || followThread) &&
        controller.currentProjectId === projectId && evidenceDialog.supported && runtime.writable &&
        !batch.sourceLock && batch.latestRevision === revision &&
        !(batch.supplements || []).some(s => s.sourceTask === batch.waitingTask && [1,2,7].includes(s.state))
    readonly property int actionCount: unresolved ? 1 : gates.length + (waitingEvidence ? 1 : 0) +
        rows.filter(t => t.signal === 1 || t.state === 7 || t.treeState === 3).length
    function requestEvidence(task) {
        // 旧消息不得把用户的确认转交给刚到达的另一份报告。
        if (!task || task !== batch.waitingTask || !canResumeEvidence) {
            failure = Design.UiText.get("当前任务或权限已变化，请刷新后核对原报告。")
            return
        }
        failure = ""
        evidenceDialog.begin()
    }
    function handleAttention() {
        if (unresolved) recovery.begin(batch.id)
        else if (gates.length === 1) participationRequested(batch.id,gates[0].id)
        else if (gates.length) { if (!showingProgress) progressRequested() }
        else if (canResumeEvidence) requestEvidence(batch.waitingTask)
        else if (batch.waitingReason === 3 && attention) {
            // 进入原询问并保留参与标签，避免将补充信息发到普通任务会话。
            const opened = runtime.openParticipationNotice(attention.id)
            failure = opened.error || (opened.session ? "" : Design.UiText.get("询问尚未就绪，请稍后再试。"))
            if (opened.session) conversationRequested(opened.session, attention.id, null)
        } else if (attention) inspect(attention.id,false)
    }
    property bool usageVisible: false
    required property string goal
    // 选中只用于本批次视图联动，打开成果仍走 inspect 的当前项目和文档校验。
    property string selectedTask: ""
    signal locateReport(string task)
    signal followLatestRequested()
    function selectTask(task) {
        if (!observing || controller.currentProjectId !== projectId || !rows.some(t => t.id === task)) return
        selectedTask = task
        locateReport(task)
    }
    signal goalRequested()
    readonly property int reportCount: rows.filter(t => t.report === 1).length
    readonly property bool unresolved: batch.state === 7 || !!batch.replanTask
    readonly property string phase: Design.UiText.get(batch.replanTask ? "新方案待确认" : batch.waitingReason === 3 ? "等你补充信息" :
        batch.waitingReason === 2 ? "等待环境恢复" : batch.waitingReason === 1 ? "等待新证据" :
        gates.length && batch.deliveryDecision === 1 ? "技术验收通过 · 等你确认" :
        !unresolved && gates.length && !batch.deliveryGate ? "待审批" :
        Graph.runLabel(batch))
    readonly property string summary: waitingEvidence ?
        [attention ? name(attention) : "", batch.supplement?.limit ?
            Design.UiText.format("自动补验 %1/%2",[batch.supplement.used,batch.supplement.limit]) : "",
         batch.detail].filter(Boolean).join(" · ") :
        batch.waitingReason || batch.replanTask ? batch.detail : unresolved ? Design.UiText.get("请核对原执行后继续。") : gates.length ? Graph.runDetail(batch,Design.UiText.get) || gates[0].name :
        batch.state === 4 ? Design.UiText.format("团队已完成 %1 项任务，整理了 %2 份成果。",[rows.length,reportCount]) :
        focusTask ? [name(focusTask),focusTask.title,status(focusTask)].filter(Boolean).join(" · ") :
        batch.detail || Design.UiText.format("%1 份成果 · %2 项任务",[reportCount,rows.length])
    onExpandedChanged: if (!expanded) usageVisible = false
    property string failure: ""
    readonly property var rows: batch.tasks || []
    // 消息流与顶部统一过滤自动终审，保留普通人工审批。
    readonly property var gates: (batch.gates || []).filter(g => g.purpose !== 2)
    readonly property var attention: rows.find(t => t.id === batch.waitingTask) || rows.find(t => t.signal === 1) || rows.find(t => t.treeState === 3 || t.state === 7 || t.state === 5 || t.state === 8)
    readonly property var active: attention || rows.find(t => t.state === 3 && t.hasRun === 1 && !t.engineWait) ||
        rows.find(t => [2,3].includes(t.state)) || rows.find(t => t.state === 1)
    readonly property var focusTask: gates.length ? null : active
    readonly property bool live: [1,2,7].includes(batch.state)
    signal conversationRequested(string session, string task, var anchor)
    signal documentRequested(string member, string task, string digest)
    signal flowRequested(string run)
    signal feedbackRequested(string binding)
    signal participationRequested(string run, string token)
    spacing: 4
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
        if (row.treeState === 3) return Design.UiText.get("汇总冲突")
        if (row.state === 3 && row.signal !== 1 && row.engineWait) return row.engineWait
        const alert = ({1:"等待工具审批",2:"重复操作",3:"重复循环",4:"长时间无响应"})[row.signal]
        return Design.UiText.get(alert || ["待确认","排队中","启动中","执行中","已完成","失败","已取消","待核对","受阻"][row.state] || "待核对")
    }
    function refresh() {
        if (!(observing || followThread) || !projectId || controller.currentProjectId !== projectId || !requirementId || revision < 1) return
        const next = runtime.conversationDelivery(projectId,requirementId,revision)
        if (JSON.stringify(next) !== JSON.stringify(batch)) batch = next
    }
    function reset() {
        batch = ({}); expanded = false; failure = ""
        Qt.callLater(refresh)
    }
    function inspect(task, read) {
        failure = ""
        if (controller.currentProjectId !== projectId || !(observing || followThread)) return
        if (!rows.some(t => t.id === task && t.hasRun === 1)) {
            flowRequested(batch.id)
            return
        }
        // 老宿主没有轻量定位入口时兼容原详情协议，阅读成果仍取完整详情。
        const item = !read && typeof runtime.workflowGraphTaskTarget === "function"
            ? runtime.workflowGraphTaskTarget(batch.id, task) : runtime.workflowGraphTaskDetails(batch.id, task)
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
        function onChanged() { if ((root.observing || root.followThread) && !update.running) update.start() }
    }
    // 审批到达不一定改变任务状态，只在本页有活跃执行时检查。
    Timer { id: update; interval: 150; onTriggered: root.refresh() }
    Timer { running: (root.observing || root.followThread) && root.live; interval: 2500; repeat: true; onTriggered: root.refresh() }

    Design.EvidenceRecheckDialog {
        id: evidenceDialog
        runtime: root.runtime
        projectId: (root.observing || root.followThread) && root.controller.currentProjectId === root.projectId ? root.projectId : ""
        batchId: root.batch.id || ""
        waitingTask: root.canResumeEvidence ? root.batch.waitingTask : ""
    }
    Design.GraphRecoveryDialog {
        id: recovery
        runtime: root.runtime
        onInspectRequested: (task, binding) => root.inspect(task, false)
    }
    // 终审不随历史消息滚出视口。两次确认之间重新读取版本、报告和审批人。
    GridLayout {
        id: sign
        Layout.fillWidth: true
        columns: width < 420 ? 1 : 2
        readonly property var pending: root.gates.length === 1 ? root.gates[0] : null
        readonly property string key: JSON.stringify([root.identity,root.batch.id,root.batch.deliveryVersion,
                                                       pending?.id,pending?.reportTask,pending?.reviewer])
        property string captured: ""
        property string issue: ""
        onKeyChanged: { captured = ""; issue = "" }
        onVisibleChanged: if (!visible) captured = ""
        visible: root.observing && root.controller.currentProjectId === root.projectId &&
            pending?.purpose === 1 && !!pending.reviewer && !!pending.reportTask && pending.reportTask === root.batch.deliveryTask &&
            root.batch.deliveryDecision === 1 && !root.unresolved && !root.attention &&
            !root.batch.sourceLock && root.batch.latestRevision === root.revision && root.runtime.writable
        function decide() {
            const before = key
            const accepted = captured === before
            captured = ""
            issue = ""
            root.refresh()
            if (!visible || before !== key) return
            const task = root.rows.find(t => t.id === pending.reportTask && t.report === 1 && t.hasRun === 1)
            const owners = {}
            if (task) owners[task.id] = task.member
            const service = root.runtime
            if (!task || typeof service.readableReportTasks !== "function" ||
                !service.readableReportTasks(root.projectId,root.batch.id,owners).includes(task.id) ||
                !visible || before !== key ||
                !service.graphParticipationContexts(root.batch.id,pending.id).some(c => c.binding === pending?.reviewer)) {
                issue = Design.UiText.get("请核对终审报告与员工授权")
                return
            }
            if (!visible || before !== key) return
            if (!accepted) { captured = key; return }
            if (!service.workflowGraphAction(root.batch.id,4,pending.id)) issue = service.error
            root.refresh()
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: sign.issue || (sign.captured ? "确认签收此版本？" : "独立验收通过 · 待签收") +
                "  " + (root.batch.deliveryVersion || "").slice(0,8)
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font.pixelSize: Design.Theme.bodySize
            color: sign.issue ? Design.Theme.danger : Design.Theme.text
        }
        RowLayout {
            Design.DialogAction {
                text: Design.UiText.get(sign.captured ? "取消" : "验收报告")
                quiet: true
                onClicked: {
                    if (sign.captured) sign.captured = ""
                    else root.inspect(sign.pending.reportTask,true)
                }
            }
            Design.DialogAction {
                primary: true
                text: Design.UiText.get(sign.captured ? "确认通过" : "确认交付")
                onClicked: sign.decide()
            }
        }
    }
    Design.ConversationProgress {
        // 正常交付由消息承载。仅在没有回报或异常中断时保留独立处置入口。
        visible: root.unresolved ? !root.showingProgress :
            (!root.reportCount && !root.showingProgress) || !!root.attention || root.batch.state === 5 ||
            (!root.reportCount && root.gates.length > 0)
        Layout.fillWidth: true
        expanded: root.expanded
        attention: root.unresolved || root.gates.length > 0 || !!root.attention || root.batch.deliveryOutcome === Graph.Deferred
        summary: [root.focusTask && root.phase === root.status(root.focusTask) && !root.batch.waitingReason && !root.batch.deliveryVersion ? "" : root.phase, root.batch.deliveryVersion ? Graph.runDetail(root.batch,Design.UiText.get) :
            root.gates.length || root.focusTask || root.batch.state !== 4 ? root.summary : ""].filter(Boolean).join(" · ")
        // 图中只统计实际派发，未走到的分支不能算作未完成任务。
        count: !root.waitingEvidence && root.rows.length ? Design.UiText.format("已完成 %1 项",[root.rows.filter(t => t.state === 4).length]) : ""
        action: root.batch.replanTask ? Design.UiText.get("核对新方案") : root.unresolved ? Design.UiText.get("核对执行") : root.gates.length ? Design.UiText.get("在会话中处理") : root.canResumeEvidence ? Design.UiText.get("提交证据") : root.batch.waitingReason === 3 ? Design.UiText.get("回答问题") : root.attention ? Design.UiText.get("查看任务") : ""
        onActionRequested: root.handleAttention()
        onToggleRequested: root.expanded = !root.expanded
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
                    Design.InterfaceLabel {
                        Layout.fillWidth: true; text: Design.UiText.get("团队分工")
                        font.pixelSize: Design.Theme.sectionSize; font.weight: Font.Medium; color: Design.Theme.text
                    }
                    Design.IconButton { iconName: "close"; tooltip: Design.UiText.get("收起分工"); onClicked: root.expanded = false }
                }
                Design.InterfaceLabel {
                    Layout.fillWidth: true; text: root.summary; textFormat: Text.PlainText
                    wrapMode: Text.Wrap; elide: Text.ElideRight; maximumLineCount: 3
                    color: Design.Theme.secondary; font.pixelSize: Design.Theme.bodySize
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
                                    Design.DefaultAvatar { anchors.fill: parent; visible: !!line.person; identity: line.person || "" }
                                    Design.Icon { visible: !line.person; anchors.centerIn: parent; name: line.gate ? "approval" : "agent" }
                                }
                                Design.InterfaceLabel {
                                    Layout.fillWidth: true; Layout.minimumWidth: 0
                                    text: line.gate ? line.title : [line.person,root.role(line.modelData)].filter(Boolean).join("    ") || line.title
                                    textFormat: Text.PlainText; elide: Text.ElideRight
                                    font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium; color: Design.Theme.text
                                }
                                Design.InterfaceLabel {
                                    text: [line.stateText,line.usage].filter(Boolean).join(" · ")
                                    font.pixelSize: Design.Theme.captionSize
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
                                Design.InterfaceLabel {
                                    Layout.fillWidth: true; Layout.minimumWidth: 0
                                    text: line.gate ? "" : root.taskLabel(line.modelData)
                                    textFormat: Text.PlainText; elide: Text.ElideRight
                                    font.pixelSize: Design.Theme.bodySize; color: fileLink.enabled ? Design.Theme.accent : Design.Theme.secondary
                                }
                                Design.Icon { visible: fileLink.enabled; name: "right" }
                            }
                            onClicked: root.inspect(line.modelData.id,true)
                        }
                        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
                    }
                }
                Design.ParallelDelivery {
                    Layout.fillWidth: true
                    trees: root.batch.trees || []
                    onOpenRequested: task => {
                        const detail = root.runtime.workflowGraphTaskDetails(root.batch.id,task)
                        if (!detail.task?.treeUrl || !Qt.openUrlExternally(detail.task.treeUrl))
                            root.failure = detail.error || Design.UiText.get("成果当前不可读")
                    }
                    onRetryRequested: dispatch => {
                        if (!root.runtime.workflowGraphAction(root.batch.id,6,dispatch))
                            root.failure = root.runtime.error
                    }
                }
                Design.InterfaceLabel {
                    visible: root.expanded && root.usageVisible
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize; elide: Text.ElideRight
                    text: {
                        const seconds = Math.round((Date.parse(root.batch.updatedAt)-Date.parse(root.batch.createdAt))/1000)
                        const time = !root.live && seconds >= 0 ? Design.UiText.format("耗时 %1 秒",[seconds]) : ""
                        const usage = root.batch.runs && !root.batch.missing ? root.batch.tokens + " tokens" : Design.UiText.get("用量不完整")
                        return [time,usage].filter(Boolean).join(" · ")
                    }
                }
                Design.InterfaceLabel {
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
    Design.InterfaceLabel {
        Layout.fillWidth: true
        visible: !!root.failure && !root.expanded
        text: Design.UiText.error(root.failure)
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Design.Theme.warning
    }

}
