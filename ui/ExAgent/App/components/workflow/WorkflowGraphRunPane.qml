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
    onSelectedTaskChanged: if (documentView) documentView.contentItem.contentY = 0
    property string selectedNode: ""
    property bool selectionPinned: false
    property bool showRunMessages: true
    property bool showConsole: true
    property bool creating: false
    property bool managing: false
    readonly property real overviewMargin: showConsole && !dashboard.opened && !managing ? Math.max(0, (width - 960) / 2) : 0
    signal editRequested()
    // 只有前台活动批次需要刷新运行计时。刷新不触发派发。
    Timer {
        interval: 2000
        running: root.visible && root.record.state === 1
        repeat: true
        onTriggered: root.refresh()
    }
    // 在切换批次和项目时重置选择，避免滚动位置和上次选中的任务串到新批次。
    onSelectedRunChanged: {
        failure = ""
        managing = false
        creating = false
        selectionPinned = false
        selectedNode = ""
        selectedTask = ""
        details = ({})
        section = 0
        showConsole = true
        showRunMessages = true
        dashboard.dismiss()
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
    spacing: 10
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
        showConsole = true
        showRunMessages = true;
        selectionPinned = false;
        selectedTask = "";
        selectedNode = "";
        section = 0;
        refresh();
    }
    function inspectTask(id) {
        const source = (record.history || []).find(e => e.task === id) || (record.tokens || []).find(t => t.task === id);
        showConsole = false;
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
    // 阅读时只留返回入口与批次身份，签收、暂停和草稿保存都回到概览处理。
    RowLayout {
        Layout.fillWidth: true
        Layout.leftMargin: root.overviewMargin
        Layout.rightMargin: root.overviewMargin
        Layout.topMargin: root.showConsole ? 12 : 0
        Layout.bottomMargin: root.showConsole ? 6 : 0
        spacing: 18
        Design.IconButton {
            visible: !root.showConsole
            iconName: "back"
            tooltip: "返回概览"
            onClicked: {
                root.showRunMessages = true
                root.showConsole = true
                root.refresh()
            }
        }
        Design.InterfaceLabel {
            visible: root.showConsole
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: root.record.graph?.name || "项目流程"
            textFormat: Text.PlainText
            font.pixelSize: Design.Theme.displaySize
            font.weight: Font.DemiBold
            color: Design.Theme.text
            elide: Text.ElideRight
        }
        // 常用入口给出可读名称，紧凑窗口保留原图标与键盘提示。
        Design.DialogAction {
            visible: root.showConsole && !!root.record.id && root.width >= 690 && !root.managing
            quiet: true
            text: dashboard.messagesOpen ? "收起消息" : "运行消息"
            onClicked: dashboard.toggleMessages()
        }
        Design.IconButton {
            visible: root.showConsole && !!root.record.id && (root.width < 690 || root.managing)
            iconName: "activity"
            tooltip: "运行消息"
            iconColor: dashboard.messagesOpen ? Design.Theme.accent : Design.Theme.secondary
            onClicked: dashboard.toggleMessages()
        }
        Design.DialogAction {
            visible: root.showConsole && root.managing
            text: "节点详情"
            onClicked: {
                root.showConsole = false
                root.showRunMessages = false
                root.refresh()
            }
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true
            visible: !root.showConsole
            textFormat: Text.PlainText
            text: (root.showRunMessages ? "运行消息" : "节点详情") + "    /    " + (root.record.graph?.name || "流程") + "   v" + (root.record.version || "") + "   ·   " + root.selectedRun.slice(0,8)
            elide: Text.ElideRight
            color: Design.Theme.secondary
        }
        Design.InterfaceLabel {
            visible: !root.showConsole
            color: Design.Theme.secondary
            text: Graph.runLabel(root.record)
        }
        Design.DialogAction {
            visible: root.showConsole && !root.fixedRun && (root.managing || !root.record.id)
            text: "流程设计"
            onClicked: root.editRequested()
        }
        Design.IconButton {
            visible: root.showConsole && !!root.record.id
            iconName: root.managing ? "close" : "more"
            tooltip: root.managing ? "收起操作" : "批次与操作"
            onClicked: {
                root.managing = !root.managing
                if (!root.managing) root.creating = false
            }
        }
        Design.DialogAction {
            visible: root.showConsole && (root.record.state === 7 || !!root.record.replanTask)
            text: root.record.replanTask ? "核对新方案" : "核对执行"
            primary: true
            onClicked: recovery.begin(root.selectedRun)
        }
    }
    Rectangle { visible: !root.showConsole; Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
    RowLayout {
        Layout.fillWidth: true
        spacing: 12
        visible: root.showConsole && !root.fixedRun && (!root.runs.length || root.creating)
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
        font.pixelSize: Design.Theme.captionSize
        color: Design.Theme.secondary
        visible: root.showConsole && !root.fixedRun && (!root.runs.length || root.creating)
        text: Design.UiText.get("每批最多64项 Agent 任务、512条节点事件；循环次数会消耗同一执行预算。")
    }
    Design.InterfaceLabel {
        visible: root.showConsole && !root.fixedRun && !root.versions.length
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        text: Design.UiText.get("先在设计模式校验并发布版本，再运行固定快照。")
        color: Design.Theme.secondary
    }
    RowLayout {
        Layout.fillWidth: true
        visible: root.showConsole && root.managing
        Design.DialogAction {
            visible: !root.fixedRun && root.runs.length > 0
            text: root.creating ? "收起" : "新建运行"
            onClicked: root.creating = !root.creating
        }
        // 固定批次只显示该快照的摘要，不提供无法使用的批次选择器。
        Design.InterfaceLabel {
            visible: !!root.fixedRun
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: root.record.id ? [Graph.headline(root.record.goal || ""), "v" + root.record.version,
                                    Design.UiText.get(Graph.runLabel(root.record))].filter(Boolean).join(" · ") : ""
            textFormat: Text.PlainText
            font.pixelSize: Design.Theme.bodySize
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
            id: batchPicker
            onModelChanged: Qt.callLater(() => batchPicker.currentIndex = Qt.binding(() => root.runs.findIndex(r => r.id === root.selectedRun)))
            model: root.runs.map(r => "v" + r.version + " · " + r.id.slice(0,8) + " · " + r.goal.replace(/\s+/g, " ").slice(0, 50) + " · " + Design.UiText.get(Graph.runLabel(r)))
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
            visible: root.record.state === 2 && !root.record.replanTask
            text: Design.UiText.get("恢复")
            onClicked: root.operate(2)
        }
        Design.DialogAction {
            visible: [1, 2].includes(root.record.state)
            text: Design.UiText.get("取消运行")
            onClicked: cancelReview.open()
        }
    }
    Design.InterfaceLabel {
        visible: !!root.failure
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        text: root.failure
        color: Design.Theme.danger
    }
    Repeater {
        model: root.showConsole ? root.approvals : []
        delegate: Rectangle {
            id: gate
            required property var modelData
            Layout.fillWidth: true
            Layout.leftMargin: root.overviewMargin
            Layout.rightMargin: root.overviewMargin
            // 只有唯一的最终签收关卡使用交付封面，并行审批保留各自的独立操作。
            readonly property bool finalReview: root.record.deliveryGate === modelData.node
            readonly property bool featured: finalReview && root.approvals.length === 1 && root.height >= 520 && !root.managing
            readonly property bool passed: finalReview && root.record.deliveryDecision === 1
            readonly property var reviewer: dashboard.tasks.find(t => t.id === root.record.deliveryTask)
            readonly property color ink: featured ? Design.Theme.coverInk : Design.Theme.text
            implicitHeight: actions.implicitHeight + (featured ? 40 : 24)
            color: Design.Theme.surface
            border.color: featured ? "transparent" : Design.Theme.border
            radius: featured ? 14 : Design.Theme.messageRadius
            gradient: featured ? cover : null
            Gradient {
                id: cover
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: Design.Theme.coverBase }
                GradientStop { position: 0.54; color: Design.Theme.coverEdge }
                GradientStop { position: 1; color: Design.Theme.accent }
            }
            Design.BrandRibbon {
                visible: gate.featured && gate.width >= 680
                anchors.right: parent.right
                anchors.rightMargin: 9
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(425, gate.width * 0.47)
                height: gate.height - 8
                onCover: true
            }
            ColumnLayout {
                id: actions
                anchors.fill: parent
                anchors.leftMargin: gate.featured ? 22 : 14
                anchors.rightMargin: gate.featured && gate.width >= 680 ? gate.width * 0.45 : 14
                anchors.topMargin: gate.featured ? 20 : 12
                anchors.bottomMargin: anchors.topMargin
                spacing: gate.featured ? 8 : 4
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    font.pixelSize: gate.featured ? Design.Theme.displaySize : Design.Theme.sectionSize
                    font.weight: Font.DemiBold
                    text: gate.featured && gate.passed && root.record.state === 1 ? "交付已就绪，等你验收" :
                          gate.finalReview ? Graph.runLabel(root.record) :
                          (root.record.graph?.nodes || []).find(n => n.id === gate.modelData.node)?.name || "人工审批"
                    color: gate.ink
                }
                Design.InterfaceLabel {
                    visible: gate.featured && gate.passed
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    color: gate.ink
                    opacity: 0.88
                    elide: Text.ElideRight
                    font.pixelSize: Design.Theme.bodySize
                    text: (gate.reviewer ? dashboard.person(gate.reviewer.member) + " 已完成独立验收" : "技术验证通过") +
                          (root.record.deliveryVersion ? "    ·    版本 " + root.record.deliveryVersion.slice(0,7) : "")
                }
                Flow {
                    Layout.fillWidth: true
                    Layout.topMargin: gate.featured ? 6 : 0
                    spacing: 8
                    Design.DialogAction {
                        visible: !root.fixedRun
                        text: Design.UiText.get(gate.finalReview ? "确认验收" : "批准")
                        primary: true
                        palette.accent: gate.featured ? gate.ink : Design.Theme.accent
                        palette.brightText: gate.featured ? Design.Theme.coverBase : Design.Theme.accentForeground
                        implicitHeight: gate.featured ? 36 : Design.Theme.dialogButtonHeight
                        leftPadding: 18
                        rightPadding: 18
                        enabled: root.record.state === 1 && (!gate.finalReview || gate.passed)
                        onClicked: root.operate(4, gate.modelData.id)
                    }
                    Design.DialogAction {
                        visible: gate.finalReview && !!root.record.deliveryTask
                        text: "验收依据"
                        quiet: true
                        palette.windowText: gate.featured && !hovered && !down ? gate.ink : Design.Theme.text
                        implicitHeight: gate.featured ? 36 : Design.Theme.dialogButtonHeight
                        onClicked: root.inspectTask(root.record.deliveryTask)
                    }
                    Design.DialogAction {
                        visible: !!root.fixedRun || root.managing
                        text: Design.UiText.get("在会话中处理")
                        enabled: root.record.state === 1
                        onClicked: root.fixedRun ? root.participationRequested(root.fixedRun, gate.modelData.id)
                                                 : participationDialog.show(root.selectedRun, gate.modelData.id)
                    }
                    Design.DialogAction {
                        visible: gate.finalReview && root.record.revisionReviewAvailable === 1
                        enabled: root.record.state === 1
                        text: Design.UiText.get("复验新版")
                        onClicked: root.operate(7, gate.modelData.id)
                    }
                    Design.DialogAction {
                        text: Design.UiText.get("拒绝")
                        quiet: true
                        palette.windowText: gate.featured && !hovered && !down ? gate.ink : Design.Theme.text
                        implicitHeight: gate.featured ? 36 : Design.Theme.dialogButtonHeight
                        enabled: root.record.state === 1
                        visible: !root.fixedRun
                        onClicked: root.operate(5, gate.modelData.id)
                    }
                }
            }
        }
    }
    Design.WorkflowConsole {
        Layout.leftMargin: root.overviewMargin
        Layout.rightMargin: root.overviewMargin
        id: dashboard
        onProposeEdit: if (!root.fixedRun) root.editRequested()
        employees: root.employees
        approvalVisible: root.approvals.length > 0
        visible: root.showConsole && !!root.record.id
        Layout.fillWidth: true
        Layout.fillHeight: true
        record: root.record
        rows: root.progressRows
        filesAllowed: !root.fixedRun
        evidenceEnabled: !!evidenceDialog.waitingTask
        onEvidenceRequested: (run,task) => {
            if (run === root.selectedRun && task && task === evidenceDialog.waitingTask)
                evidenceDialog.begin()
        }
        members: root.controller.directory?.data?.members || []
        requirements: root.runtime?.data?.requirements || []
        onInspect: (run, task, page) => {
            if (!run || run !== root.selectedRun || !task) return
            root.inspectTask(task)
            root.section = page === 1 && root.fixedRun || page === 4 && !root.details.reworkFeedback ? 0 : page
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
            approvalHint: ""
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

        Rectangle { Layout.fillHeight: true; implicitWidth: 1; color: Design.Theme.border }
        ColumnLayout {
            id: nodeReader
            // 切换节点或阅读类型只淡入右栏，左侧任务与滚动位置不动。
            transform: Design.EntranceMotion {
                id: nodeMotion
                targetItem: nodeReader
                stationary: true
                contentKey: JSON.stringify([root.selectedTask, root.section])
            }
            opacity: nodeMotion.contentOpacity
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 16
            RowLayout {
                Layout.fillWidth: true
                spacing: 12
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 5
                    Design.InterfaceLabel {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: (root.record.graph?.nodes || []).find(n => n.id === root.selectedNode)?.name || "节点详情"
                        font.pixelSize: Design.Theme.displaySize
                        font.weight: Font.DemiBold
                        color: Design.Theme.text
                        elide: Text.ElideRight
                    }
                    Design.InterfaceLabel {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: [root.details.task?.member, root.details.verification?.version ?
                               (root.selectedTask === root.record.deliveryTask && root.record.deliveryVersion === root.details.verification.version ? "当前版本 " : "历史版本 ") +
                               root.details.verification.version.slice(0,12) : "",
                               root.details.verification?.resolved?.length ? "已补齐 " + root.details.verification.resolved.length : "",
                               root.details.verification?.missing?.length ? "缺证 " + root.details.verification.missing.length : ""].filter(Boolean).join("    ·    ")
                        visible: !!text
                        font.pixelSize: Design.Theme.bodySize
                        color: Design.Theme.secondary
                    }
                }
                Design.DialogAction {
                    visible: root.section === 0 && !!taskResult.review
                    text: taskResult.jsonMode ? "查看排版" : "JSON"
                    onClicked: { taskResult.jsonMode = !taskResult.jsonMode; documentView.contentItem.contentY = 0 }
                }
                Design.DialogAction {
                    visible: root.section === 0 && !!taskResult.review
                    text: "复制原文"
                    onClicked: root.controller.copyText(taskResult.source)
                }
                Design.DialogSelect {
                    id: contentPicker
                    Layout.preferredWidth: 128
                    visible: !!root.selectedTask
                    Accessible.name: "节点内容"
                    readonly property var options: [0,1,2,3,4].filter(i => i === 4 ? !!root.details.reworkFeedback : i !== 1 || !root.fixedRun)
                    model: options.map(i => ["文档","文件","AI 讨论","操作记录","返工反馈"][i])
                    currentIndex: options.indexOf(root.section)
                    onModelChanged: Qt.callLater(() => currentIndex = Qt.binding(() => options.indexOf(root.section)))
                    onActivated: i => root.section = options[i]
                }
            }
            Design.WorkflowDecision {
                Layout.fillWidth: true
                record: root.record
                event: !root.selectedTask || root.section === 3 ? [...(root.record.history || [])].reverse().find(e => e.node === root.selectedNode
                        && (!root.selectedTask || !e.task || e.task === root.selectedTask)) || ({}) : ({})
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
                    id: taskResult
                    inlineControls: false
                    proseSize: Design.Theme.bodySize
                    // 限定长文行宽，给原生滚动条留出可点击的边距。
                    width: Math.max(0, Math.min(780, documentView.availableWidth - 14))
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
    Design.EvidenceRecheckDialog {
        id: evidenceDialog
        runtime: root.runtime
        projectId: root.visible && root.controller.currentProjectId === root.projectId ? root.projectId : ""
        batchId: root.selectedRun
        waitingTask: root.showConsole && root.record.id === root.selectedRun && !root.fixedRun &&
            dashboard.evidenceWait?.supplement?.busy !== 1 && !root.record.sourceLock && root.runtime.writable && supported && !!projectId ? dashboard.evidenceTask : ""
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
