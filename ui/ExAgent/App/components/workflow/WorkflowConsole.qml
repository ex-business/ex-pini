pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "WorkflowGraph.js" as Graph
import ExAgent.App as Design

// 控制台只映射当前批次的授权投影，操作仍交给原流程和成果阅读器复核。
Item {
    id: panel
    required property var record
    required property var rows
    required property var requirements
    property bool filesAllowed: true
    required property var employees
    enum Side { Closed, Messages, Details }
    property int side: WorkflowConsole.Closed
    readonly property bool opened: side !== WorkflowConsole.Closed
    readonly property bool messagesOpen: side === WorkflowConsole.Messages
    readonly property bool expanded: side === WorkflowConsole.Details
    function dismiss() { side = WorkflowConsole.Closed }
    function toggleMessages() { side = messagesOpen ? WorkflowConsole.Closed : WorkflowConsole.Messages }
    function toggleDetails() { side = expanded ? WorkflowConsole.Closed : WorkflowConsole.Details }
    Keys.onEscapePressed: event => { event.accepted = panel.opened; if (panel.opened) panel.dismiss() }
    onSideChanged: if (opened) closeSide.forceActiveFocus()
    property bool approvalVisible: false
    required property var members
    signal proposeEdit()
    readonly property var experience: record.experienceRecords || []
    signal inspect(string run, string task, int page)
    signal evidenceRequested(string run, string task)
    property bool evidenceEnabled: false
    readonly property var view: record.executionOverview || ({})
    // 连接等待包含已启动的握手。仅扣除仍在队列里的服务等待，保留后台排队总数。
    readonly property int queuedForWork: Math.max(0, (view.queuedTasks || 0) - (view.queuedServiceWaits || 0))
    readonly property var advice: view.recommendation || ({})
    readonly property var usage: record.resources || ({})
    readonly property var tasks: usage.tasks || []
    readonly property var taskById: new Map(tasks.map(t => [t.id,t]))
    readonly property var attempts: view.attempts || []
    readonly property var work: view.responsibilities || []
    readonly property var report: record.retrospective
    readonly property string batch: record.id || ""
    readonly property bool signedOff: record.deliveryOutcome === Graph.Accepted
    readonly property var verifier: taskById.get(latest)
    readonly property string elapsed: duration(report?.elapsedMs ?? (now - Date.parse(record.createdAt || "")))
    readonly property int teamSize: new Set(work.map(w => w.member).filter(Boolean)).size
    // 标题和数据行按同一列宽排版。窄栏隐藏完成时间，优先保留节点和人员。
    readonly property bool roomy: body.width >= 530
    readonly property int peopleWidth: roomy ? Math.round(body.width * 0.26) : 94
    readonly property int statusWidth: roomy ? 136 : 96
    readonly property bool narrow: width < 780
    property string selected: ""
    property bool showExperience: false
    readonly property var focusTask: work.find(w => w.task === selected) || work.find(w => [2,3,7].includes(w.state)) || work[work.length-1]
    readonly property var meter: tasks.find(t => t.id === focusTask?.task)
    readonly property var rounds: attempts.filter(a => a.task === focusTask?.task)
    readonly property var links: focusTask?.dependencies || []
    readonly property var backoffs: tasks.reduce((all,t) => all.concat(t.connections || []), [])
    readonly property string delayText: {
        const measured = backoffs.filter(c => c.backoffMs >= 0)
        return measured.length ? duration(measured.reduce((total,c) => total+c.backoffMs,0)) +
               (measured.length < usage.runs ? "（部分）" : "") : "未知"
    }
    readonly property var waiting: tasks.filter(t => t.engineWait)
    // 只处理可唯一定位的等待项。并行分支的缺项和报告不能合并到同一个提交按钮。
    readonly property var evidenceWaits: record.state === 1 ?
        (record.tokens || []).filter(t => t.wait === 1 && t.state === 1 && !!t.task) : []
    readonly property var evidenceWait: evidenceWaits.length === 1 ? evidenceWaits[0] : null
    readonly property string evidenceTask: evidenceWait?.task || ""
    readonly property var latest: record.deliveryTask || ""
    // 保留图内员工节点顺序，时间来自同一任务的末轮记录，不将并行显示顺序当作实际依赖。
    readonly property var steps: rows.filter((r,i) => record.graph?.nodes?.[i]?.kind === 1)
    readonly property var lastAttempts: {
        const byTask = new Map()
        for (const a of attempts)
            if (!byTask.has(a.task) || byTask.get(a.task).attempt < a.attempt) byTask.set(a.task,a)
        return byTask
    }
    readonly property var current: rows.filter(r => r.running || r.attention || r.queueHint)
    readonly property double now: record.state === 1 || record.state === 2 || record.state === 7 ? clock : Date.parse(record.updatedAt || "")
    property double clock: Date.now()
    Timer {
        running: panel.visible && [1,2,7].includes(panel.record.state)
        interval: 1000
        repeat: true
        onTriggered: panel.clock = Date.now()
    }
    // 同一批次打开侧栏或查看正文时保留阅读位置，仅在批次变更时归位。
    onBatchChanged: {
        dismiss()
        selected = ""
        showExperience = false
        clock = Date.now()
        Qt.callLater(() => {
            for (const area of [taskScroll, detailScroll]) {
                const flick = area.contentItem as Flickable
                if (flick) flick.contentY = flick.originY
            }
        })
    }
    function duration(ms) {
        if (!Number.isFinite(ms) || ms < 0) return "未知"
        if (ms < 60000) return (ms/1000).toFixed(1) + " 秒"
        const seconds = Math.floor(ms/1000)
        return Math.floor(seconds/60) + " 分 " + seconds%60 + " 秒"
    }
    function titleOf(id) { return taskById.get(id)?.title || id.slice(0,8) }
    function person(id) { return members.find(m => m.id === id)?.name || "员工 " + String(id || "").slice(0,8) }
    function tokens(u) { return u && u.runs > u.missing ? String(u.tokens) + (u.missing ? "（部分）" : "") : "未知" }
    function stamp(s) { return s ? Qt.formatDateTime(new Date(s),"MM-dd hh:mm:ss") : "未知" }
    function count(origin) { return attempts.filter(a => a.retryOrigin === origin).length }
    // 人工关卡按每次进入与退出配对。尚未决策时仅累计到观察时刻。
    readonly property double human: {
        if (report) return report.humanWaitMs
        const open = new Map()
        let ms = 0
        for (const e of record.history || []) {
            const n = record.graph?.nodes?.find(node => node.id === e.node)
            if (n?.kind !== 5 || n.purpose === 2) continue
            if (e.state === 2) open.set(e.node, Date.parse(e.at))
            if ([4,5].includes(e.state) && open.has(e.node)) {
                ms += Date.parse(e.at) - open.get(e.node)
                open.delete(e.node)
            }
        }
        open.forEach(t => ms += now-t)
        return ms
    }
    clip: true
    component Line: Design.InterfaceLabel {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        textFormat: Text.PlainText
        color: Design.Theme.secondary
        font.pixelSize: Design.Theme.bodySize
        wrapMode: Text.Wrap
    }
    component Heading: Line {
        color: Design.Theme.text
        font.pixelSize: Design.Theme.sectionSize
        font.weight: Font.DemiBold
    }
    component Rule: Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 1
        color: Design.Theme.border
    }
    ScrollView {
        id: taskScroll
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: panel.width - (panel.opened && !panel.narrow ? inspector.width + 18 : 0)
        visible: !panel.narrow || !panel.opened
        contentWidth: availableWidth
        clip: true
        ColumnLayout {
            id: body
            width: Math.max(0, taskScroll.availableWidth - 4)
            spacing: 0
            Rectangle {
                id: overview
                Layout.fillWidth: true
                visible: !panel.approvalVisible || !!panel.record.detail || panel.record.state !== 1
                readonly property bool problem: [5,7].includes(panel.record.state)
                readonly property int inset: width < 500 ? 14 : 22
                implicitHeight: summary.implicitHeight + 2 * inset
                radius: 14
                // 状态由标题和图标表达，避免整块底色遮盖任务和验收入口。
                color: Design.Theme.sidebar
                border.color: Design.Theme.divider
                ColumnLayout {
                    id: summary
                    anchors.fill: parent
                    anchors.margins: overview.inset
                    spacing: 8
                    RowLayout {
                        spacing: 10
                        Rectangle {
                            visible: panel.signedOff
                            implicitWidth: 23; implicitHeight: 23; radius: 12
                            color: Design.Theme.accent
                            Design.Icon {
                                anchors.centerIn: parent
                                width: 16; height: 16; name: "check"
                                color: Design.Theme.accentForeground
                            }
                        }
                        Heading {
                            text: panel.signedOff ? "交付已签收" : Graph.runLabel(panel.record)
                            color: overview.problem ? Design.Theme.danger : Design.Theme.text
                            font.pixelSize: overview.width < 500 ? Design.Theme.pageTitleSize : Design.Theme.displaySize
                        }
                    }
                    Line {
                        visible: !!panel.record.managerMember
                        text: visible ? "项目经理 · " + panel.person(panel.record.managerMember) + "    ·    只读统筹" : ""
                    }
                    Line {
                        readonly property var plan: panel.view.managerPlan
                        visible: !!plan
                        text: !plan ? "" : "需求 v" + plan.revision + "    ·    同版验收 " + plan.verified + "/" + plan.total +
                              "    ·    " + plan.next + (plan.pending?.length ? "\n待核对 " + plan.pending.join("、") : "")
                    }
                    Line {
                        readonly property var stages: panel.view.managerPlan?.stages || []
                        visible: stages.length > 0
                        text: visible ? "阶段记录 " + stages.length + "    ·    最近完成 " + stages[stages.length - 1].title : ""
                    }
                    Repeater {
                        model: panel.view.managerResources?.queue || []
                        delegate: Line {
                            required property var modelData
                            Layout.fillWidth: true
                            text: (["等调度","等前置任务","等员工或会话","等执行名额","等配置","等工作树","等目录","等占用释放","等模型服务"][modelData.reason] || "等核对")
                                + " · 已等 " + panel.duration(modelData.waitMs)
                                + (modelData.estimateMs ? " · 按本批中位数估计还需 " + panel.duration(modelData.estimateMs) : " · 暂无法估时")
                                + (modelData.priorityInMs === 0 ? " · 已优先排队" : "")
                        }
                    }
                    Repeater {
                        model: panel.view.managerRecovery || []
                        delegate: Line {
                            required property var modelData
                            Layout.fillWidth: true
                            text: "派发 " + String(modelData.dispatch || "").slice(0,8) + " · " + modelData.reason
                        }
                    }
                    Repeater {
                        model: panel.view.managerReports || []
                        delegate: RowLayout {
                            id: handoff
                            required property var modelData
                            Layout.fillWidth: true
                            Line {
                                Layout.fillWidth: true
                                text: handoff.modelData.code + " · " + panel.person(handoff.modelData.recipient) + " · " +
                                      (["待核对","等待依赖","已分配","处理中","待复审","复审通过","需要裁决","已关闭"][handoff.modelData.status] || "待核对")
                            }
                            Design.DialogAction {
                                text: "原问题"
                                onClicked: panel.inspect(panel.batch,handoff.modelData.parent,0)
                            }
                            Design.DialogAction {
                                visible: !!handoff.modelData.answer
                                text: "答复"
                                onClicked: panel.inspect(panel.batch,handoff.modelData.answer,0)
                            }
                            Design.DialogAction {
                                visible: !!handoff.modelData.review
                                text: "复审"
                                onClicked: panel.inspect(panel.batch,handoff.modelData.review,0)
                            }
                        }
                    }
                    Line {
                        // 只读原批验收记录，不从已完成节点数推断签收。
                        text: [panel.signedOff && panel.verifier ? panel.person(panel.verifier.member) + " 完成独立验收" : "",
                               panel.signedOff && panel.record.deliveryVersion ? "版本 " + panel.record.deliveryVersion.slice(0,8) : "",
                               "已完成 " + (panel.view.completedTasks || 0) + " 项", "总耗时 " + panel.elapsed].filter(Boolean).join("    ·    ")
                    }
                    Line {
                        visible: !panel.signedOff && !!text
                        color: Design.Theme.text
                        text: [panel.record.detail || panel.advice.reason, panel.current.filter(r => r.id !== panel.evidenceWait?.node)
                            .map(r => r.queueHint || r.title + " · " + r.employee).join("、")].filter(Boolean).join("\n")
                    }
                    Line {
                        visible: !!panel.evidenceTask
                        text: {
                            if (!panel.evidenceTask) return ""
                            const item = panel.work.find(w => w.task === panel.evidenceTask)
                            const receipt = panel.view.coverage?.report
                            const progress = panel.evidenceWait.supplement
                            return [item?.member ? Design.UiText.get("复验人") + " " + panel.person(item.member) : "",
                                    receipt?.task === panel.evidenceTask && receipt.missingCount ?
                                        Design.UiText.format("待补验 %1 项", [receipt.missingCount]) : "",
                                    progress?.limit ? Design.UiText.format("自动补验 %1/%2",[progress.used,progress.limit]) : ""]
                                    .filter(Boolean).join("    ·    ")
                        }
                    }
                    Flow {
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        visible: !!panel.evidenceTask
                        spacing: 8
                        Design.DialogAction {
                            visible: panel.filesAllowed && panel.evidenceEnabled
                            primary: true
                            text: Design.UiText.get("提交证据")
                            onClicked: panel.evidenceRequested(panel.batch,panel.evidenceTask)
                        }
                        Design.DialogAction {
                            quiet: true; palette.windowText: Design.Theme.accent
                            text: Design.UiText.get("查看缺项")
                            onClicked: panel.inspect(panel.batch,panel.evidenceTask,0)
                        }
                    }
                    Line {
                        visible: !panel.signedOff && !!panel.advice.actor && (panel.expanded || [2,5,7].includes(panel.record.state))
                        text: (panel.advice.actor || "") + "   →   " + (panel.advice.until || "")
                    }
                    Design.DialogAction {
                        visible: panel.signedOff && !!panel.latest
                        Layout.topMargin: 6
                        primary: true
                        text: "验收依据"
                        onClicked: panel.inspect(panel.batch,panel.latest,0)
                    }
                }
            }
            RowLayout {
                Layout.topMargin: 18
                Layout.bottomMargin: 10
                Layout.fillWidth: true
                spacing: 10
                Heading { text: "团队进度"; font.pixelSize: Design.Theme.pageTitleSize }
                Line {
                    visible: panel.roomy
                    Layout.fillWidth: false
                    text: [panel.teamSize ? panel.teamSize + " 位成员" : "",
                           panel.view.runningTasks ? panel.view.runningTasks + " 项执行中" : "",
                           panel.view.managerResources?.held > panel.view.runningTasks ? "含等待共占用 " + panel.view.managerResources.held + " 项" : "",
                           panel.view.toolWaits ? panel.view.toolWaits + " 项等审批" : "",
                           panel.view.serviceWaits ? panel.view.serviceWaits + " 项等连接" : "",
                           panel.queuedForWork ? panel.queuedForWork + " 项排队" : ""].filter(Boolean).join("    ·    ")
                }
                Design.DialogAction {
                    quiet: true
                    palette.windowText: Design.Theme.accent
                    text: panel.expanded ? "收起详情" : "运行详情  ›"
                    Accessible.name: panel.expanded ? "收起详情" : "运行详情"
                    onClicked: panel.toggleDetails()
                }
            }
            Rectangle {
                Layout.fillWidth: true
                visible: panel.steps.length > 0 && panel.roomy
                implicitHeight: 34
                color: Qt.tint(Design.Theme.background, Qt.alpha(Design.Theme.secondary, 0.065))
                radius: 7
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 46
                    anchors.rightMargin: 36
                    spacing: 14
                    Line { text: "流程节点"; font.pixelSize: Design.Theme.captionSize }
                    Line { text: "负责人"; font.pixelSize: Design.Theme.captionSize; Layout.fillWidth: false; Layout.preferredWidth: panel.peopleWidth }
                    Line {
                        text: panel.signedOff ? "最近完成" : "状态 / 时间"
                        font.pixelSize: Design.Theme.captionSize; horizontalAlignment: Text.AlignRight
                        Layout.fillWidth: false; Layout.preferredWidth: panel.statusWidth
                    }
                }
            }
            Repeater {
                model: panel.steps.length
                delegate: Rectangle {
                    id: node
                    required property int index
                    readonly property var row: panel.steps[index] || ({})
                    readonly property var job: panel.work.find(w => w.task === row.task)
                    readonly property var pool: panel.record.staffing?.[row.id]
                    readonly property bool picked: panel.expanded && !!job && panel.focusTask?.task === job.task
                    readonly property var last: panel.lastAttempts.get(row.task)
                    readonly property bool done: row.state === 4 && !row.failed
                    readonly property string personName: job ? panel.person(job.member) : row.employee || ""
                    readonly property bool roomy: panel.roomy
                    Layout.fillWidth: true
                    implicitHeight: Math.max(56, rowBody.implicitHeight + 16)
                    color: picked || hover.hovered && !!job ? Design.Theme.selected : "transparent"
                    radius: Design.Theme.messageRadius
                    Accessible.role: Accessible.Button
                    Accessible.name: (row.title || "") + " · " + (row.status || "")
                    Accessible.onPressAction: selectJob()
                    activeFocusOnTab: !!job
                    border.width: activeFocus ? 1 : 0
                    border.color: Design.Theme.accent
                    function selectJob() {
                        if (!job) return
                        // 简洁模式直接打开正文，详细模式保留并排定位依赖的操作。
                        if (!panel.expanded) {
                            panel.inspect(panel.batch, job.task, 0)
                            return
                        }
                        panel.selected = job.task

                    }
                    Keys.onReturnPressed: selectJob()
                    Keys.onSpacePressed: selectJob()
                    HoverHandler { id: hover; cursorShape: node.job ? Qt.PointingHandCursor : Qt.ArrowCursor }
                    TapHandler { onTapped: node.selectJob() }
                    Rectangle {
                        x: 20
                        width: 1
                        y: node.index === 0 ? parent.height / 2 : 0
                        height: parent.height - y - (node.index === panel.steps.length - 1 ? parent.height/2 : 0)
                        color: Design.Theme.border
                    }
                    RowLayout {
                        id: rowBody
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 14
                        Rectangle {
                            Layout.preferredWidth: 24
                            Layout.preferredHeight: 24
                            radius: 12
                            color: node.done ? Design.Theme.sidebar : Design.Theme.surface
                            border.color: node.done ? "transparent" : node.row.failed ? Design.Theme.danger : node.row.running ? Design.Theme.accent : Design.Theme.border
                            Design.Icon {
                                visible: node.done
                                anchors.centerIn: parent
                                width: 15
                                height: 15
                                name: "check"
                                color: Design.Theme.secondary
                            }
                            Rectangle {
                                visible: !node.done && (node.row.failed || node.row.running)
                                anchors.centerIn: parent
                                width: 8
                                height: width
                                radius: 4
                                color: node.row.failed ? Design.Theme.danger : Design.Theme.accent
                            }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 3
                            Line {
                                color: Design.Theme.text
                                font.pixelSize: Design.Theme.sectionSize
                                font.weight: Font.Medium
                                text: node.row.title || ""
                            }
                            // 同一节点可以接手多次答疑，时间和打开的内容均对应最后一项关联任务。
                            Line {
                                readonly property string jobTitle: panel.taskById.get(node.row.task)?.title || ""
                                visible: !!jobTitle && jobTitle !== node.row.title
                                font.pixelSize: Design.Theme.captionSize
                                text: (node.done ? "最近 · " : "") + jobTitle
                            }
                        }
                        RowLayout {
                            // 固定人员列的起点，姓名长度与替补标记不改变相邻行的对齐。
                            Layout.fillWidth: false
                            Layout.minimumWidth: panel.peopleWidth
                            Layout.maximumWidth: Layout.minimumWidth
                            spacing: 8
                            Design.DefaultAvatar {
                                visible: !!node.personName && node.roomy
                                Layout.preferredWidth: 26
                                Layout.preferredHeight: 26
                                identity: node.personName
                            }
                            Line {
                                text: node.personName + (node.pool?.choice > 0 ? (panel.expanded ? " · 替补 " + panel.person(node.pool.members[0]) : " · 替补") : "")
                            }
                        }
                        Line {
                            Layout.fillWidth: false
                            Layout.preferredWidth: panel.statusWidth
                            visible: !node.done || node.roomy
                            horizontalAlignment: Text.AlignRight
                            text: node.done && node.last?.updatedAt ? Qt.formatDateTime(new Date(node.last.updatedAt),"hh:mm") : node.row.status || ""
                            color: node.row.running ? Design.Theme.accent : node.row.failed ? Design.Theme.danger : Design.Theme.secondary
                        }
                        Design.Icon {
                            name: "right"
                            opacity: node.job ? (hover.hovered ? 1 : 0.72) : 0
                            color: Design.Theme.secondary
                            Layout.preferredWidth: 14
                            Layout.preferredHeight: 14
                        }
                    }
                }
            }
        }
    }
    // 两种内容共用右侧检查区。窄窗口保留列表实例，关闭时仍回到同一行。
    Item {
        id: inspector
        transform: Design.EntranceMotion {
            id: inspectionMotion
            targetItem: inspector
            horizontal: true
            contentKey: String(panel.side)
        }
        opacity: inspectionMotion.contentOpacity
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: panel.narrow ? panel.width : Math.min(510, panel.width * 0.46)
        visible: panel.opened
        Rectangle {
            visible: !panel.narrow
            width: 1
            height: parent.height
            color: Design.Theme.border
        }
        ColumnLayout {
            anchors.fill: parent
            anchors.leftMargin: panel.narrow ? 0 : 20
            spacing: 14
            RowLayout {
                Layout.fillWidth: true
                Heading { text: panel.messagesOpen ? "运行消息" : "运行详情" }
                Design.IconButton {
                    id: closeSide
                    iconName: "close"
                    tooltip: "关闭侧栏"
                    onClicked: panel.dismiss()
                }
            }
            Design.WorkflowRunMessageFeed {
                visible: panel.messagesOpen
                Layout.fillWidth: true
                Layout.fillHeight: true
                employees: panel.employees
                record: panel.record
                onTaskRequested: (runId, task) => {
                    if (runId && runId === panel.batch && task) panel.inspect(runId,task,0)
                }
            }
            ScrollView {
                id: detailScroll
                visible: panel.expanded
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: availableWidth
                ColumnLayout {
                    width: Math.max(0, detailScroll.availableWidth - 10)
                    spacing: 12
                    Line {
                        visible: !!panel.view.taskBudget
                        text: {
                            const b = panel.view.taskBudget
                            return b ? (b.stages > 1 ? "第 " + b.stage + " / " + b.stages + " 阶段    ·    " : "") + "任务余额 " + b.remaining + "    ·    预计至少还需 " + b.minimum
                                     + "    ·    " + (b.margin < 0 ? "名额不足，请核对当前阶段" : "可用于返工和补验 " + b.margin) : ""
                        }
                    }
                    Flow {
                        visible: !!panel.view.milestones?.length
                        Layout.fillWidth: true
                        spacing: 6
                        Repeater {
                            model: panel.view.milestones || []
                            delegate: Design.DialogAction {
                                required property var modelData
                                text: modelData.title
                                onClicked: panel.inspect(panel.batch, modelData.task, 0)
                            }
                        }
                    }
                    Heading { text: "交付与验收" + (panel.record.deliveryVersion ? "    ·    " + panel.record.deliveryVersion.slice(0,12) : "") }
                    Line {
                        visible: !panel.latest
                        text: panel.record.deliveryGate || panel.record.graph?.nodes?.some(n => n.kind === 5 && n.purpose === 1) ? "等待独立验收回执" : "本流程未设置交付签收"
                    }
                    Flow {
                        visible: !!panel.latest
                        Layout.fillWidth: true
                        spacing: 6
                        Design.DialogAction { text: "验收依据"; onClicked: panel.inspect(panel.batch,panel.latest,0) }
                        Design.DialogAction { visible: panel.filesAllowed; text: "验收附件"; onClicked: panel.inspect(panel.batch,panel.latest,1) }
                    }
                    Rule {}
                    Heading { text: panel.meter ? panel.meter.title + "   ·   " + panel.person(panel.meter.member) : "等待派发" }
                    Line { visible: !!panel.meter; text: (panel.meter?.actualModel || "模型待回执") + "   ·   Token " + panel.tokens(panel.meter) + (panel.focusTask?.deliveryVersion ? "   ·   " + panel.focusTask.deliveryVersion.slice(0,10) : "") }

                    Line {
                        // 账本只保留末轮派发前总等待，不把依赖、员工或目录占用归为同一种原因。
                        visible: Number.isFinite(panel.meter?.scheduling?.waitMs)
                        text: "末轮派发前等待   " + panel.duration(panel.meter?.scheduling?.waitMs)
                    }
                    Design.DialogSelect {
                        Layout.fillWidth: true
                        visible: panel.links.length > 0
                        Accessible.name: "定位依赖任务"
                        model: ["上游 " + panel.links.length + " 项   ·   " + panel.links.slice(-2).map(id => panel.titleOf(id)).join("、")].concat(panel.links.map(id => panel.titleOf(id) + " · " + id.slice(0,8)))
                        onActivated: i => {
                            const id = panel.links[i-1]
                            if (id && panel.work.some(w => w.task === id)) panel.selected = id
                            currentIndex = 0
                        }
                    }
                    Repeater {
                        model: panel.rounds
                        delegate: Line {
                            required property var modelData
                            readonly property var connection: panel.backoffs.find(c => c.dispatch === modelData.dispatch)
                            text: "第 " + modelData.attempt + " 轮   ·   " + modelData.dispatch.slice(0,8) + "   ·   " + panel.stamp(modelData.updatedAt) + "\n" +
                                (["","排队","启动","执行中","完成","失败","取消","待核对","阻塞"][modelData.state] || "待核实") +
                                (modelData.run ? "   ·   运行 " + modelData.run.slice(0,8) : "") +
                                (connection?.cause ? "   ·   " + (["","超时","连接断开","模型限流","服务繁忙"][connection.cause] || "原因未知") : "") +
                                (modelData.retryOrigin ? "   →   " + ["","人工重试","自动恢复","定向补验"][modelData.retryOrigin] + (modelData.requeuedAt ? " " + panel.stamp(modelData.requeuedAt) : "") : "")
                        }
                    }
                    Flow {
                        Layout.fillWidth: true
                        visible: !!panel.meter
                        spacing: 6
                        Design.DialogAction { text: "成果"; onClicked: panel.inspect(panel.batch,panel.focusTask.task,0) }
                        Design.DialogAction { text: "讨论"; onClicked: panel.inspect(panel.batch,panel.focusTask.task,2) }
                        Design.DialogAction { text: "操作记录"; onClicked: panel.inspect(panel.batch,panel.focusTask.task,3) }
                    }
                    Rule {}
                    Design.DialogAction {
                        // 连续退回导致暂停推荐时始终显示提醒，普通历史按需展开。
                        visible: panel.experience.length > 0
                        quiet: true
                        leftPadding: 0
                        text: (panel.showExperience ? "收起项目经验" : "查看项目经验") + "  ·  " + panel.experience.length
                        onClicked: panel.showExperience = !panel.showExperience
                    }
                    Line {
                        visible: panel.showExperience && !!panel.record.experienceStats
                        text: {
                            const s = panel.record.experienceStats
                            if (!s) return ""
                            const n = s.passed + s.returned
                            return "本批采用 " + s.adopted + "  ·  拒绝 " + s.declined + "  ·  待复验 " + (s.adopted - n)
                                + (n ? "  ·  采用后复验通过 " + s.passed + "/" + n + "（" + Math.round(100*s.passed/n) + "%）" : "")
                        }
                    }
                    Repeater {
                        model: panel.showExperience ? panel.experience : panel.experience.filter(e => e.state === 3)
                        delegate: ColumnLayout {
                            required property var modelData
                            Layout.fillWidth: true
                            Line {
                                text: modelData.state === 4 ? "独立验收通过  ·  " + modelData.version.slice(0,12)
                                      : modelData.state === 2 ? "验收退回  ·  " + modelData.review.slice(0,8)
                                      : "经验 " + modelData.reference + (modelData.cited ? "  ·  交接已引用" : "  ·  已注入，未确认采用") + "\n" + modelData.reason
                            }
                            Line {
                                visible: !!modelData.repair || !!modelData.response
                                text: (modelData.response === 1 ? "员工声明采用" : modelData.response === 2 ? "员工明确拒绝" : "未声明采用")
                                    + (modelData.returnedTask ? " · 复验仍被退回" : modelData.check ? " · 已独立复验通过" : modelData.repair ? " · 尚无通过结论" : "")
                            }
                            Line {
                                visible: modelData.state === 3
                                text: "连续两次收到建议后仍被退回，已暂停推荐。建议把重复检查提前到开发自检，核对两份退回报告后再发布。"
                            }
                            Flow {
                                Layout.fillWidth: true
                                spacing: 6
                                Design.DialogAction {
                                    text: modelData.state === 4 ? "查看独立报告" : modelData.state === 2 ? "查看整改与复验" : "核对交接"
                                    onClicked: panel.inspect(panel.batch,modelData.task,modelData.state === 2 ? 4 : 0)
                                }
                                Design.DialogAction {
                                    visible: modelData.state === 3 && panel.filesAllowed
                                    text: "审阅流程设计"
                                    onClicked: panel.proposeEdit()
                                }
                            }
                        }
                    }
                    Heading { text: "恢复记录" }
                    Line { text: "握手重连 " + panel.tasks.reduce((n,t) => n+t.startRetries,0) + "   ·   人工重试 " + panel.count(1) + "   ·   自动恢复 " + panel.count(2) + "   ·   补验 " + panel.count(3) + (panel.usage.recoveries > panel.count(1)+panel.count(2)+panel.count(3) ? "   ·   部分来源未知" : "") }
                    Heading { text: "资源用量    ·    Token " + panel.tokens(panel.usage) }
                    Line { text: "末轮累计   排队 " + panel.duration(panel.usage.knownQueueMs) + "   ·   执行 " + panel.duration(panel.usage.knownExecutionMs) + " / " + panel.duration(panel.usage.executionBudgetMs) + "\n人工等待 " + panel.duration(panel.human) + "   ·   工具审批 " + panel.duration(panel.usage.knownApprovalMs) + (panel.usage.missingTiming ? "（部分计时缺失）" : "") }
                    Line { text: "外部等待（重连退避，含在执行内） " + panel.delayText + "  " + panel.waiting.map(t => t.title + " · " + t.engineWait).join("、") + "   ·   费用未知" }
                    Design.ProjectLeadReview {
                        Layout.fillWidth: true
                        visible: panel.expanded && !!identity
                        compact: true
                        onTaskRequested: id => panel.inspect(panel.batch,id,0)
                        requirements: panel.requirements
                        overview: panel.record.executionOverview
                        members: panel.members
                    }
                    Line { visible: !!panel.report; text: panel.report ? Graph.retrospective(panel.record) : "" }
                }
            }
        }
    }
}
