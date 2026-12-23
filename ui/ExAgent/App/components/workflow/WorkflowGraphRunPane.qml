pragma ComponentBehavior: Bound
import QtQuick
import "WorkflowGraph.js" as Graph
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 图运行只负责投影与操作，派发、授权和恢复全部交给团队插件。
ColumnLayout {
    id: root
    signal participationRequested(string run, string token)
    required property var controller
    required property var runtime
    required property string projectId
    signal executionRequested(string session)
    property var versions: []
    property var runs: []
    property string fixedRun: ""
    onFixedRunChanged: Qt.callLater(refresh)
    Component.onCompleted: Qt.callLater(refresh)
    property string selectedRun: ""
    property string selectedTask: ""
    property string selectedNode: ""
    property bool selectionPinned: false
    property bool showRunMessages: true
    // 在切换批次和项目时重置选择，避免滚动位置和上次选中的任务串到新批次。
    onSelectedRunChanged: {
        failure = ""
        selectionPinned = false
        selectedNode = ""
        selectedTask = ""
        details = ({})
        section = 0
        showRunMessages = true
        runMessages.positionViewAtBeginning()
    }
    property var details: ({})
    onDetailsChanged: if (section === 4 && !details.reworkFeedback) section = 0
    property string failure: ""
    property int section: 0
    property var record: ({})
    property var employees: []
    readonly property var progressRows: Graph.progressRecords(root.record,root.employees,s => Design.UiText.get(s))
    readonly property var queueHints: progressRows.filter(row => !!row.queueHint).map(row => row.queueHint)
    readonly property var approvals: (record.tokens || []).filter(t => t.state === 2)
    spacing: 16
    readonly property var nodeTasks: {
        const direct = (record.history || []).filter(e => e.node === selectedNode && !!e.task).map(e => e.task).concat((record.tokens || []).filter(t => t.node === selectedNode && !!t.task).map(t => t.task));
        const source = direct.length ? direct : (record.tokens || []).filter(t => t.node === selectedNode)
            // Qt 的脚本引擎不支持 flatMap，按令牌顺序汇总上游任务。
            .reduce((ids, token) => ids.concat(token.context || []), []);
        return Array.from(new Set(source));
    }
    function refresh() {
        if (!visible || !projectId)
            return;
        const next = runtime.workflowGraphRuns(projectId).filter(r => !fixedRun || r.id === fixedRun);
        if (JSON.stringify(next) !== JSON.stringify(runs))
            runs = next;
        if (!runs.some(r => r.id === selectedRun))
            selectedRun = runs[0]?.id || "";
        if (selectedRun) {
            const value = runtime.workflowGraphRunDetails(selectedRun);
            if (JSON.stringify(value) !== JSON.stringify(record))
                record = value;
        } else
            record = ({});
        // 消息列表只读批次事件，切到节点详情才读取对应任务的文档和会话。
        if (showRunMessages) {
            details = ({})
            return
        }
        if (!selectionPinned) {
            const current = (record.tokens || []).find(t => t.state === 1) || (record.tokens || []).find(t => t.state === 2);
            const last = [...(record.history || [])].reverse().find(e => !!e.task);
            selectedNode = current?.node || last?.node || record.graph?.nodes?.[0]?.id || "";
            const recent = nodeTasks[nodeTasks.length - 1] || "";
            selectedTask = recent;
        }
        if (!selectedTask)
            details = ({});
        if (selectedTask) {
            const nextDetails = runtime.workflowGraphTaskDetails(selectedRun, selectedTask);
            if (JSON.stringify(nextDetails) !== JSON.stringify(details))
                details = nextDetails;
        }
    }
    function operate(operation, token) {
        failure = runtime.workflowGraphAction(selectedRun, operation, token || "") ? "" : runtime.error;
        refresh();
    }
    function inspect(id) {
        selectedRun = id;
        showRunMessages = true;
        selectionPinned = false;
        selectedTask = "";
        selectedNode = "";
        section = 0;
        refresh();
    }
    function inspectTask(id) {
        const source = (record.history || []).find(e => e.task === id) || (record.tokens || []).find(t => t.task === id);
        showRunMessages = false;
        selectedNode = source?.node || "";
        selectionPinned = true;
        section = 0;
        chooseTask(id);
    }
    function chooseTask(id) {
        selectedTask = id;
        details = runtime.workflowGraphTaskDetails(selectedRun, id);
    }
    onVisibleChanged: if (visible)
        refresh()
    onProjectIdChanged: {
        if (startReview && startReview.visible) startReview.close()
        selectedRun = "";
        selectedTask = "";
        details = ({});
        refresh();
    }
    Connections {
        target: root.runtime
        function onChanged() {
            root.refresh();
        }
    }
    RowLayout {
        Layout.fillWidth: true
        spacing: 12
        visible: !root.fixedRun
        Design.DialogSelect {
            id: version
            Layout.preferredWidth: 140
            model: root.versions.map(v => "v" + v.revision)
            Accessible.name: Design.UiText.get("运行发布版本")
        }
        Design.DialogInput {
            id: goal
            Layout.fillWidth: true
            maximumLength: 4096
            placeholderText: Design.UiText.get("本次运行目标")
            Accessible.name: Design.UiText.get("本次运行目标")
        }
        Design.DialogAction {
            text: Design.UiText.get("启动流程")
            primary: true
            enabled: root.versions.length > 0 && goal.text.trim().length > 0 && root.runtime.writable
            onClicked: skillCheck.begin(Design.WorkflowSkillReview.Launch,
                {version:root.versions[version.currentIndex]?.revision || 0, goal:goal.text}, "")
        }
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        font.pixelSize: 12
        color: Design.Theme.secondary
        visible: !root.fixedRun
        text: Design.UiText.get("每批最多64项 Agent 任务、512条节点事件；循环次数会消耗同一执行预算。")
    }
    Design.InterfaceLabel {
        visible: !root.fixedRun && !root.versions.length
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        text: Design.UiText.get("先在设计模式校验并发布版本，再运行固定快照。")
        color: Design.Theme.secondary
    }
    RowLayout {
        Layout.fillWidth: true
        // 固定批次只显示该快照的摘要，不提供无法使用的批次选择器。
        Design.InterfaceLabel {
            visible: !!root.fixedRun
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: root.record.id ? [Graph.headline(root.record.goal || ""), "v" + root.record.version,
                                    Design.UiText.get(Graph.runLabel(root.record))].filter(Boolean).join(" · ") : ""
            textFormat: Text.PlainText
            font.pixelSize: 14
            font.weight: Font.Medium
            color: Design.Theme.text
            elide: Text.ElideRight
        }
        Design.DialogAction {
            visible: !!root.record.id
            text: "技能与证据"
            onClicked: skillCheck.inspect(root.record)
        }
        Design.DialogSelect {
            Layout.fillWidth: true
            visible: !root.fixedRun
            model: root.runs.map(r => "v" + r.version + " · " + r.goal.replace(/\s+/g, " ").slice(0, 50) + " · " + Design.UiText.get(Graph.runLabel(r)))
            currentIndex: root.runs.findIndex(r => r.id === root.selectedRun)
            Accessible.name: Design.UiText.get("流程运行历史")
            onActivated: i => root.inspect(root.runs[i].id)
        }
        Design.DialogAction {
            visible: root.record.state === 1
            text: Design.UiText.get("暂停")
            onClicked: root.operate(1)
        }
        Design.DialogAction {
            visible: root.record.state === 2
            text: Design.UiText.get("恢复")
            onClicked: root.operate(2)
        }
        Design.DialogAction {
            visible: root.record.state === 7
            text: Design.UiText.get("核对执行")
            onClicked: recovery.begin(root.selectedRun)
        }
        Design.DialogAction {
            visible: [1, 2].includes(root.record.state)
            text: Design.UiText.get("取消运行")
            onClicked: cancelReview.open()
        }
    }
    Design.InterfaceLabel {
        visible: !!root.failure || !!root.record.detail || !!root.record.deliveryGate
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        text: root.failure || (root.record.deliveryGate || root.record.state === 4 ?
            [Graph.runDetail(root.record,Design.UiText.get),Design.UiText.get(Graph.runLabel(root.record))].filter(Boolean).join(" · ") :
            root.record.detail || "")
        color: root.failure || root.record.state === 5 ? Design.Theme.danger : Design.Theme.secondary
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        visible: !!root.record.retrospective || root.queueHints.length > 0
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        maximumLineCount: 4
        elide: Text.ElideRight
        color: Design.Theme.secondary
        text: root.record.retrospective ? Graph.retrospective(root.record) : root.queueHints.join("\n")
        ToolTip.visible: reportHover.hovered
        ToolTip.text: text
        HoverHandler { id: reportHover }
    }
    Repeater {
        model: root.approvals
        delegate: Rectangle {
            id: gate
            required property var modelData
            Layout.fillWidth: true
            implicitHeight: 56
            color: Design.Theme.selected
            radius: Design.Theme.messageRadius
            RowLayout {
                anchors.fill: parent
                anchors.margins: 12
                spacing: 8
                Design.Icon {
                    name: "approval"
                    Layout.preferredWidth: 20
                    Layout.preferredHeight: 20
                }
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: (root.record.graph?.nodes || []).find(n => n.id === gate.modelData.node)?.name || Design.UiText.get("人工审批")
                    color: Design.Theme.text
                }
                Design.DialogAction {
                    text: Design.UiText.get("在会话中处理")
                    enabled: root.record.state === 1
                    onClicked: root.fixedRun ? root.participationRequested(root.fixedRun, gate.modelData.id)
                                             : participationDialog.show(root.selectedRun, gate.modelData.id)
                }
                // 签收前文件发生变化时，按原批次重新调用独立审核人，保留人工签收。
                Design.DialogAction {
                    visible: root.record.deliveryGate === gate.modelData.node && root.record.revisionReviewAvailable === 1
                    enabled: root.record.state === 1
                    text: Design.UiText.get("复验新版")
                    onClicked: root.operate(7, gate.modelData.id)
                }
                Design.DialogAction {
                    text: Design.UiText.get("拒绝")
                    enabled: root.record.state === 1
                    visible: !root.fixedRun
                    onClicked: root.operate(5, gate.modelData.id)
                }
                Design.DialogAction {
                    readonly property bool finalReview: root.record.deliveryGate === gate.modelData.node
                    text: Design.UiText.get(finalReview ? "确认验收" : "批准")
                    primary: true
                    enabled: root.record.state === 1 && (!finalReview || root.record.deliveryDecision === 1)
                    visible: !root.fixedRun
                    onClicked: root.operate(4, gate.modelData.id)
                }
            }
        }
    }
    RowLayout {
        Layout.fillWidth: true
        spacing: 12
        Design.WorkbenchTab {
            text: Design.UiText.get("运行消息")
            checked: root.showRunMessages
            onClicked: {
                root.showRunMessages = true
                root.details = ({})
            }
        }
        Design.WorkbenchTab {
            text: Design.UiText.get("节点详情")
            checked: !root.showRunMessages
            onClicked: {
                root.showRunMessages = false
                root.refresh()
            }
        }
        Item { Layout.fillWidth: true }
    }
    Design.WorkflowRunMessageFeed {
        id: runMessages
        employees: root.employees
        visible: root.showRunMessages
        Layout.fillWidth: true
        Layout.fillHeight: true
        record: root.record
        onTaskRequested: (runId, task) => {
            // 防止批次切换时迟到的点击选中其他批次的任务。实际读取仍经过宿主授权。
            if (runId && runId === root.selectedRun && task)
                root.inspectTask(task)
        }
    }
    RowLayout {
        visible: !root.showRunMessages
        Layout.fillWidth: true
        Layout.fillHeight: true
        spacing: 24
        Design.WorkflowProgressPane {
            Layout.preferredWidth: Math.min(280, root.width * 0.34)
            Layout.maximumWidth: 280
            Layout.minimumWidth: 180
            Layout.fillHeight: true
            approvalHint: Design.UiText.get("等待审批时，不依赖该审批的分支可继续执行。")
            records: root.progressRows
            selectedId: root.selectedNode
            onRecordRequested: record => {
                root.selectionPinned = true;
                root.selectedNode = record.id;
                if (record.task)
                    root.chooseTask(record.task);
                else {
                    root.selectedTask = "";
                    root.details = ({});
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 12
            RowLayout {
                Layout.fillWidth: true
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    text: (root.record.graph?.nodes || []).find(n => n.id === root.selectedNode)?.name || Design.UiText.get("节点详情")
                    font.pixelSize: 14
                    font.weight: Font.Medium
                    color: Design.Theme.text
                    elide: Text.ElideRight
                }
                Design.InterfaceLabel {
                    visible: !!root.details.task?.member
                    text: root.details.task?.member || ""
                    font.pixelSize: 12
                    color: Design.Theme.secondary
                }
            }
            Design.WorkflowDecision {
                Layout.fillWidth: true
                record: root.record
                event: [...(root.record.history || [])].reverse().find(e => e.node === root.selectedNode
                        && (!root.selectedTask || !e.task || e.task === root.selectedTask)) || ({})
            }
            Design.DialogSelect {
                visible: root.nodeTasks.length > 1
                Layout.fillWidth: true
                model: root.nodeTasks.map((id, i) => Design.UiText.get("执行") + " " + (i + 1))
                currentIndex: root.nodeTasks.indexOf(root.selectedTask)
                Accessible.name: Design.UiText.get("节点执行历史")
                onActivated: i => {
                    root.selectionPinned = true;
                    root.chooseTask(root.nodeTasks[i]);
                }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 24
                Repeater {
                    model: ["文档", "文件", "AI 讨论", "操作记录", "返工反馈"]
                    delegate: Design.WorkbenchTab {
                        required property string modelData
                        required property int index
                        text: Design.UiText.get(modelData)
                        // 会话内仅通过成果阅读器重新核验文件，避免从旧索引直接打开。
                        visible: index === 4 ? !!root.details.reworkFeedback : (!root.fixedRun || index !== 1)
                        checked: root.section === index
                        onClicked: root.section = index
                    }
                }
                Item {
                    Layout.fillWidth: true
                }
            }
            Design.InterfaceLabel {
                visible: !root.selectedTask || !!root.details.error
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                text: root.details.error ? Design.UiText.error(root.details.error) : Design.UiText.get("选择节点查看本次真实执行的成果、文件与记录。")
                color: Design.Theme.secondary
            }
            ScrollView {
                id: documentView
                visible: !!root.selectedTask && root.section === 0
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: availableWidth
                clip: true
                Design.ProjectTaskResult {
                    width: documentView.availableWidth
                    controller: root.controller
                    // 成果独立窗口复用原任务的读取复核，不能拿当前会话替代交付来源。
                    threadArtifact: root.selectedTask
                    codeWindowAllowed: !!root.selectedTask && !!root.details.document?.digest
                    source: root.details.document?.source || ""
                    identity: root.selectedRun + ":" + root.selectedTask + ":" + (root.details.document?.digest || "")
                }
            }
            Design.NodeFilesPane {
                visible: !!root.selectedTask && root.section === 1
                Layout.fillWidth: true; Layout.fillHeight: true
                controller: root.controller
                taskId: root.selectedTask
                // 固定运行视图不能借文件目录扩展可见范围。
                files: root.fixedRun ? [] : (root.details.files || [])
            }
            ScrollView {
                id: feedbackView
                visible: !!root.selectedTask && root.section === 4
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: availableWidth
                Design.InterfaceLabel {
                    width: feedbackView.availableWidth
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    text: root.details.reworkFeedback || ""
                }
            }
            Design.NodeDiscussionPane {
                visible: !!root.selectedTask && (root.section === 2 || root.section === 3)
                Layout.fillWidth: true
                Layout.fillHeight: true
                controller: root.controller
                memberId: root.details.task?.memberId || ""
                taskId: root.selectedTask
                details: root.details
                // 讨论只显示会话双方的消息，操作记录保留完整工具调用上下文。
                section: root.section === 3 ? 1 : 0
                onReloadRequested: { root.refresh(); reload() }
                onExecutionRequested: if (root.details.session)
                    root.executionRequested(root.details.session)
            }
            Item {
                visible: !root.selectedTask
                Layout.fillHeight: true
            }
        }
    }
    Design.GraphRecoveryDialog {
        id: recovery
        runtime: root.runtime
        onInspectRequested: (task, binding) => root.inspectTask(task)
    }
    Design.GraphParticipationDialog {
        id:participationDialog
        runtime:root.runtime
        onConversationOpened:session=>root.executionRequested(session)
    }
    Design.WorkflowSkillReview {
        id: skillCheck
        runtime: root.runtime
        projectId: root.projectId
        onConfirmed: {
            skillCheck.close()
            startReview.open()
        }
    }
    Design.WorkbenchConfirmDialog {
        id: startReview
        title: Design.UiText.get("启动已发布流程")
        message: Design.UiText.get("将按固定版本派发真实 Agent 任务，可能消耗模型额度；人工审批节点仍需单独批准。")
        primaryText: Design.UiText.get("启动")
        onPrimaryRequested: {
            // 第二次确认期间可能已切换项目、修改目标或重新绑定员工。旧确认不应用于新输入。
            if (root.projectId !== skillCheck.project || root.versions[version.currentIndex]?.revision !== skillCheck.input.version ||
                    goal.text !== skillCheck.input.goal) {
                startReview.close()
                root.failure = "项目、版本或运行目标已变化，请重新核对。"
                return
            }
            const stamp = skillCheck.preview.review?.stamp
            skillCheck.refresh()
            if (!stamp || stamp !== skillCheck.preview.review?.stamp || skillCheck.problems.length || skillCheck.preview.error) {
                startReview.close()
                skillCheck.issue = skillCheck.preview.error || "技能或任职已变化，请核对最新输入。"
                skillCheck.open()
                return
            }
            const id = root.runtime.startWorkflowGraph(skillCheck.project, skillCheck.input.version, skillCheck.input.goal);
            root.failure = id ? "" : root.runtime.error;
            if (id) {
                root.inspect(id);
                startReview.close();
            }
        }
    }
    Design.WorkbenchConfirmDialog {
        id: cancelReview
        title: Design.UiText.get("取消流程运行")
        message: Design.UiText.get("阻止后续派发，并请求停止当前任务。现有记录保留；停止确认前不会释放运行占用。")
        primaryText: Design.UiText.get("取消运行")
        onPrimaryRequested: {
            if (root.runtime.workflowGraphAction(root.selectedRun, 3, "")) {
                cancelReview.close();
                root.failure = "";
                root.refresh();
            } else
                cancelReview.detail = root.runtime.error;
        }
    }
}
