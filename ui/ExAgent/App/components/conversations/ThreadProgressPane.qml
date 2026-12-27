pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "ThreadProgress.js" as Progress
import "WorkflowGraph.js" as Graph

Pane {
    id: pane
    required property var delivery
    required property string projectTitle
    property var changedTasks: new Set()
    signal closeRequested()
    readonly property var batch: delivery.batch
    // 只有存在排队或外部等待时才读取流程令牌，保留当前项目、本次派发对应的数字状态。
    property var waits: new Map()
    readonly property bool observing: visible && delivery.observing && delivery.controller.currentProjectId === delivery.projectId
    readonly property bool needsTokens: observing && batch.state === 1 &&
        (!!batch.waitingReason || delivery.rows.some(t => t.state === 1))
    function updateTokens() {
        const next = new Map()
        if (needsTokens) {
            const details = delivery.runtime.workflowGraphRunDetails(batch.id)
            if (details.id === batch.id && details.project === delivery.projectId && details.state === 1) {
                const ids = new Set(delivery.rows.map(t => t.id))
                for (const t of details.tokens || []) {
                    if (ids.has(t.task)) next.set(t.task, {wait:t.wait, queueReason:t.queueReason, blockedByTask:t.blockedByTask, approvalPending:t.approvalPending})
                }
            }
        }
        if (JSON.stringify([...next]) !== JSON.stringify([...waits])) waits = next
    }
    onNeedsTokensChanged: Qt.callLater(updateTokens)
    onBatchChanged: Qt.callLater(updateTokens)
    // 仅已完整签收的历史记录折叠早期项。核对、审批、异常和更新不被摘要遮住。
    property string expandedBatch: ""
    readonly property int earlier: accepted && items.length > 8 && !changedTasks.size &&
        (!batch.deliveryTask || items.slice(-6).some(t => t.id === batch.deliveryTask)) ? items.length - 6 : 0
    readonly property bool folded: earlier > 0 && expandedBatch !== batch.id && !graphToggle.checked && items.indexOf(focusEntry) >= earlier
    readonly property int offset: folded ? earlier : 0
    Connections {
        target: pane.delivery.runtime
        function onChanged() { if (pane.needsTokens && !refresh.running) refresh.start() }
    }
    Timer { id: refresh; interval: 480; onTriggered: pane.updateTokens() }
    readonly property var items: observing ? Progress.project(delivery, waits, Design.Theme,
        reason => Graph.waitLabel(reason), text => Design.UiText.get(text)) : []
    readonly property var levels: Progress.layers(items)
    property string chosen: ""
    readonly property var focusEntry: items.find(t => t.id === chosen) ||
        items.find(t => t.approval) || items.find(t => t.id === batch.waitingTask) || items.find(t => t.running) ||
        items.find(t => t.blocker) || items.find(t => t.id === batch.deliveryTask) ||
        items[items.length - 1] || null
    readonly property var humanGates: delivery.gates.filter(g => g.purpose !== 2)
    readonly property int approvals: humanGates.length + items.filter(t => t.approval).length
    readonly property int running: items.filter(t => t.running).length
    readonly property int finished: items.filter(t => t.state === 4).length
    readonly property bool settled: !!batch.deliveryOutcome
    // 只收起已签收批次的重复提示，存在确认、异常或未完任务时仍显示完整状态。
    readonly property bool accepted: batch.state === 4 && batch.deliveryOutcome === Graph.Accepted &&
        !delivery.gates.length && !batch.waitingReason && !delivery.attention && !delivery.failure &&
        finished > 0 && finished === items.length
    readonly property bool inlineMode: folded && !shortPane && !reveal.checked && width >= 300
    readonly property bool shortPane: height < 720
    padding: width >= 320 && !shortPane ? 20 : 13
    background: Rectangle { color: Design.Theme.background }
    contentItem: ColumnLayout {
        id: frameHost
        spacing: 8
        RowLayout {
            Layout.fillWidth: true
            Design.InterfaceLabel {
                Layout.fillWidth: true; Layout.minimumWidth: 0
                text: Design.UiText.get("团队协作")
                font.pixelSize: Design.Theme.sectionSize; font.weight: Font.DemiBold
                color: Design.Theme.text; elide: Text.ElideRight
            }
            Design.InterfaceLabel {
                visible: pane.items.length > 0
                text: pane.accepted ? pane.delivery.phase : Design.UiText.format("已完成 %1 项", [pane.finished])
                font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
            }
            Design.IconButton { iconName: "close"; tooltip: Design.UiText.get("收起协作栏"); onClicked: pane.closeRequested() }
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true; Layout.minimumWidth: 0
            visible: !pane.accepted && !pane.shortPane
            text: pane.projectTitle + "  /  " + Design.UiText.format("需求 v%1",[pane.delivery.revision])
            textFormat: Text.PlainText; elide: Text.ElideRight
            font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
        }
        ScrollView {
            id: scroller
            Layout.fillWidth: true; Layout.fillHeight: true; Layout.minimumHeight: 0
            Layout.topMargin: pane.accepted || pane.shortPane ? 0 : 12
            contentWidth: availableWidth
            clip: true
            ColumnLayout {
                id: scrollContent
                width: scroller.availableWidth
                spacing: 0
                RowLayout {
                    // 矮窗优先给当前任务留出空间，依赖图仍可按需展开。
                    visible: pane.accepted || pane.shortPane
                    Layout.fillWidth: true; Layout.bottomMargin: 6
                    Design.InterfaceLabel {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: pane.accepted ? Design.UiText.format("需求 v%1", [pane.delivery.revision]) + "  ·  " +
                              Design.UiText.format("已完成 %1 项", [pane.finished]) :
                              pane.projectTitle + "  /  " + Design.UiText.format("需求 v%1",[pane.delivery.revision])
                        textFormat: Text.PlainText
                        elide: Text.ElideRight; color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize
                    }
                    Design.DialogAction {
                        id: graphToggle
                        visible: pane.items.length > 1
                        quiet: true; checkable: true
                        palette.windowText: Design.Theme.accent
                        text: Design.UiText.get(checked ? "收起依赖图" : "查看依赖图")
                    }
                }
                Design.CooperationMap {
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    visible: pane.items.length > 1 && ((!pane.accepted && !pane.shortPane) || graphToggle.checked)
                    levels: pane.levels
                    currentTask: pane.focusEntry?.id || ""
                    onPicked: task => { pane.expandedBatch = pane.batch.id; pane.chosen = task }
                }
                Design.InterfaceLabel {
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    Layout.topMargin: pane.shortPane ? 0 : 8; Layout.bottomMargin: pane.shortPane ? 6 : 14
                    horizontalAlignment: pane.shortPane ? Text.AlignLeft : Text.AlignHCenter
                    visible: !pane.accepted
                    text: [pane.delivery.unresolved ? Design.UiText.get("待核对") :
                        pane.running ? Design.UiText.format("%1 项执行中",[pane.running]) : pane.delivery.phase,
                        pane.approvals ? Design.UiText.format("%1 项待审批",[pane.approvals]) : "",
                        Design.UiText.format("已派发 %1 项",[pane.items.length])].filter(Boolean).join("  ·  ")
                    wrapMode: Text.Wrap; color: Design.Theme.secondary; font.pixelSize: Design.Theme.bodySize
                }
                // 普通审批、终审和历史结论分开显示。只有真实等待中的令牌能进入处理会话。
                Repeater {
                    model: pane.accepted ? [] : pane.settled ? [{name: Design.UiText.get("整体验收")}] : pane.humanGates
                    delegate: ColumnLayout {
                        id: gate
                        required property var modelData
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        spacing: 0
                        Rectangle {
                            Layout.alignment: Qt.AlignHCenter
                            implicitWidth: 1; implicitHeight: pane.shortPane ? 20 : 32
                            visible: !!pane.batch.deliveryGate && !!pane.batch.deliveryTask
                            color: Design.Theme.border
                        }
                        ItemDelegate {
                            id: control
                            Layout.topMargin: pane.batch.deliveryGate ? 0 : 12
                            Layout.fillWidth: true; Layout.minimumWidth: 0
                            padding: pane.shortPane ? 10 : 14
                            enabled: !!gate.modelData.id && !pane.settled
                            readonly property string title: gate.modelData.purpose === 1 ? Design.UiText.get("整体验收") : gate.modelData.name
                            readonly property string label: pane.settled ? pane.delivery.phase : Design.UiText.get("需要你确认")
                            readonly property color ink: pane.batch.deliveryOutcome === Graph.Accepted ?
                                Graph.outcomeColor(pane.batch, Design.Theme) : Design.Theme.warning
                            Accessible.role: Accessible.Button
                            Accessible.name: title + " · " + label
                            background: Rectangle {
                                radius: 7
                                color: Qt.tint(Design.Theme.background, Qt.alpha(control.ink,control.hovered ? 0.13 : 0.055))
                                border.color: control.visualFocus ? Design.Theme.accent : Qt.alpha(control.ink,0.34)
                            }
                            contentItem: ColumnLayout {
                                spacing: 10
                                Design.InterfaceLabel {
                                    Layout.fillWidth: true; Layout.minimumWidth: 0
                                    text: control.title; textFormat: Text.PlainText
                                    font.weight: Font.Medium; color: Design.Theme.text; elide: Text.ElideRight
                                }
                                Design.InterfaceLabel {
                                    text: control.label
                                    font.pixelSize: Design.Theme.captionSize; color: control.ink
                                }
                            }
                            onClicked: pane.delivery.participationRequested(pane.batch.id,gate.modelData.id)
                        }
                    }
                }
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    Layout.topMargin: 16
                    visible: !!pane.delivery.failure || (!pane.delivery.unresolved && ((!pane.items.length && !pane.delivery.gates.length) || !!pane.delivery.attention))
                    text: pane.delivery.failure ? Design.UiText.error(pane.delivery.failure) : pane.delivery.summary
                    textFormat: Text.PlainText; color: Design.Theme.warning; wrapMode: Text.Wrap
                }
                Design.DialogAction {
                    visible: pane.delivery.unresolved
                    Layout.bottomMargin: 10
                    Layout.alignment: Qt.AlignHCenter
                    primary: true
                    text: Design.UiText.get("核对执行")
                    onClicked: pane.delivery.handleAttention()
                }
                Design.DialogAction {
                    id: historyToggle
                    visible: pane.earlier > 0 && !graphToggle.checked
                    Layout.fillWidth: true; Layout.bottomMargin: 8
                    quiet: true
                    palette.windowText: Design.Theme.secondary
                    background: Rectangle {
                        radius: 7
                        color: historyToggle.hovered || historyToggle.visualFocus ? Design.Theme.hover : Design.Theme.surface
                    }
                    font.pixelSize: Design.Theme.captionSize
                    text: pane.folded ? Design.UiText.format("展开前 %1 项任务", [pane.earlier]) : Design.UiText.get("只看最近六项")
                    onClicked: {
                        if (pane.folded) pane.expandedBatch = pane.batch.id
                        else {
                            if (pane.items.indexOf(pane.focusEntry) < pane.earlier) pane.chosen = ""
                            pane.expandedBatch = ""
                        }
                    }
                }
                Repeater {
                    model: pane.folded ? pane.items.slice(pane.offset) : pane.items
                    delegate: Design.ThreadStage {
                        required property var modelData
                        required property int index
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        Layout.topMargin: pane.accepted ? 2 : 4
                        sequence: pane.accepted ? pane.offset + index + 1 : 0
                        entry: modelData
                        current: pane.focusEntry?.id === entry.id
                        updated: pane.changedTasks.has(entry.id)
                        onClicked: pane.chosen = entry.id
                    }
                }
                // 短摘要下直接放置选中任务的操作，展开完整历史后再固定到底部。
                ColumnLayout {
                    id: inlineActions
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    visible: pane.inlineMode
                }
                Design.DialogAction {
                    id: reveal
                    visible: !!pane.batch.deliveryTask
                    Layout.topMargin: pane.inlineMode ? 4 : 12
                    leftPadding: 4
                    quiet: true; checkable: true
                    text: Design.UiText.get(checked ? "收起验收依据" : "查看验收依据")
                }
                Design.RevealSection {
                    id: evidenceSection
                    contentKey: pane.batch.id || ""
                    expanded: reveal.checked
                    available: reveal.visible && pane.observing
                    Loader {
                        id: evidence
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        active: evidenceSection.displayed
                        visible: active
                        sourceComponent: Design.ThreadEvidence {
                            delivery: pane.delivery
                            onCollapse: reveal.checked = false
                            selectionView: scroller.contentItem as Flickable
                        }
                    }
                }
                Rectangle { Layout.topMargin: 12; Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.divider }
                Flow {
                    Layout.fillWidth: true; Layout.topMargin: 8
                    spacing: 4
                    Design.DialogAction {
                        visible: !!(evidence.item as Design.ThreadEvidence)?.digest
                        quiet: true; leftPadding: 0
                        text: Design.UiText.get("查看原报告")
                        palette.windowText: Design.Theme.accent
                        onClicked: pane.delivery.inspect(pane.batch.deliveryTask,true)
                    }
                    Design.DialogAction {
                        quiet: true; leftPadding: 0
                        text: Design.UiText.get("打开完整流程图")
                        palette.windowText: Design.Theme.accent
                        onClicked: pane.delivery.flowRequested(pane.batch.id)
                    }
                    Design.DialogAction {
                        quiet: true; leftPadding: 0
                        text: Design.UiText.get("分工与用量")
                        onClicked: pane.delivery.expanded = true
                    }
                }
            }
        }
        // 长流程的当前任务操作固定在视口内。极矮的停靠窗则随列表滚动，避免挤掉任务。
        Frame {
            id: actions
            transform: Design.EntranceMotion {
                id: taskMotion; targetItem: actions; stationary: true
                contentKey: pane.focusEntry?.id || ""
            }
            opacity: taskMotion.contentOpacity
            parent: pane.inlineMode ? inlineActions : pane.height >= 400 ? frameHost : scrollContent
            visible: !!pane.focusEntry
            Layout.fillWidth: true; Layout.minimumWidth: 0; Layout.topMargin: 4
            padding: pane.inlineMode ? 4 : pane.shortPane ? 8 : 14
            background: Rectangle {
                visible: !pane.inlineMode
                radius: 10; color: Design.Theme.surface; border.color: Design.Theme.divider
            }
            contentItem: ColumnLayout {
                spacing: 9
                Design.InterfaceLabel {
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    visible: !pane.inlineMode && pane.items.length > 1
                    text: pane.focusEntry?.caption || ""
                    textFormat: Text.PlainText; wrapMode: Text.Wrap
                    maximumLineCount: pane.shortPane ? 2 : 3; elide: Text.ElideRight
                    ToolTip.visible: captionHover.hovered && truncated
                    ToolTip.text: text.replace(/&/g,"&amp;").replace(/</g,"&lt;")
                    HoverHandler { id: captionHover }
                    color: Design.Theme.text; font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium
                }
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    text: pane.focusEntry?.nextStep || ""
                    visible: !!text
                    textFormat: Text.PlainText; wrapMode: Text.Wrap
                    maximumLineCount: 2; elide: Text.ElideRight
                    color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize
                }
                Flow {
                    Layout.fillWidth: true; spacing: 4
                    Design.DialogAction {
                        visible: !!pane.focusEntry?.blocker
                        quiet: true; text: Design.UiText.get("定位占用任务")
                        onClicked: if (pane.focusEntry?.blocker) pane.chosen = pane.focusEntry.blocker
                    }
                    Design.DialogAction {
                        quiet: true
                        text: Design.UiText.get(pane.focusEntry?.task.hasRun === 1 ? "打开员工会话" : "查看流程")
                        onClicked: if (pane.focusEntry) pane.delivery.inspect(pane.focusEntry.id,false)
                    }
                    Design.DialogAction {
                        visible: pane.focusEntry?.task.report === 1 && pane.focusEntry?.task.hasRun === 1
                        quiet: true; palette.windowText: Design.Theme.accent; text: Design.UiText.get("查看成果")
                        onClicked: if (pane.focusEntry) pane.delivery.inspect(pane.focusEntry.id,true)
                    }
                }
            }
        }
    }
}
