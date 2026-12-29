pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 两个入口共用只读视图。切换来源时关闭详情，避免把上一批的结论留在新批次上。
ColumnLayout {
    id: panel
    required property var overview
    required property var members
    readonly property var coverage: overview?.coverage || ({})
    required property var requirements
    // 逐行展示本批次引用的需求原文，不能用最新草稿替代历史标准。
    readonly property var lines: {
        const req = requirements.find(r => r.id === overview?.requirement && r.project === overview?.project)
        const version = req?.versions?.find(v => v.revision === overview?.revision)
        return (version?.acceptance || "").split("\n")
    }
    // 仅在界面归并相邻同文建议，原始事件保持可追溯。
    readonly property var history: {
        const groups = []
        for (const entry of (overview?.decisionHistory || []).slice().reverse()) {
            const last = groups[groups.length - 1]
            if (last && last.actor === entry.actor && last.reason === entry.reason &&
                    last.until === entry.until && last.action === entry.action && last.progress === entry.progress)
                last.times++
            else groups.push({actor: entry.actor, reason: entry.reason, until: entry.until,
                              action: entry.action, progress: entry.progress, at: entry.at, times: 1})
        }
        return groups
    }
    readonly property string identity: overview?.source || ""
    readonly property var tasks: {
        const byId = new Map()
        for (const task of overview?.responsibilities || []) byId.set(task.task, task)
        return byId
    }
    function person(id, planned) {
        if (!id && planned) return ((members || []).find(m => m.id === planned)?.name || "已分配") + "（计划）"
        const task = tasks.get(id)
        if (!task) return "待关联"
        const member = (members || []).find(m => m.id === task.member)
        return (member?.name || "任职 " + String(task.assignment || "").slice(0, 8)) + " · " + id.slice(0, 8)
    }
    // 同一审核人的两项复审不能同时占用同一会话。展示调度器给出的实际等待原因。
    function workStatus(unit) {
        if (unit.question && unit.status === 6) return "专业冲突 · 待裁决"
        if (unit.question && unit.status === 7) return "已停止"
        if (unit.state !== 1)
            return ["待派发", "已派发", "待审批", "复审通过", "等待前置任务"][unit.state] || "待核对"
        const wait = (overview?.waits || []).find(w => w.task === unit.active && w.queueReason)
        if (!wait) return unit.question ? (["", "等待前置", "已派发", "已接手", "待复审", "复审通过"][unit.status] || "待核对") : "已派发"
        const why = ["", "等待依赖", "会话占用", "并发已满", "等待核对配置", "工作树占用", "工作区占用", "等待执行租约", "模型服务退避中"]
        return (why[wait.queueReason] || "排队中") + (wait.blockedByTask ? " · " + person(wait.blockedByTask, "") : "")
    }
    visible: !!identity
    spacing: 6
    signal taskRequested(string id)
    property bool compact: false
    onIdentityChanged: details.close()
    Design.InterfaceLabel {
        visible: !panel.compact
        Layout.fillWidth: true
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        text: {
            const advice = panel.overview?.recommendation
            return advice ? panel.overview.summary + "\n" + advice.actor + " · " + advice.until : ""
        }
        color: Design.Theme.secondary
    }
    Design.ConversationRelatedItem {
        Layout.fillWidth: true
        text: panel.overview?.workPlan?.length ? "任务依赖、验收依据与负责人建议" : "验收依据与负责人建议"
        caption: panel.coverage.total ? panel.coverage.total + " 项 · 已关联记录 " + panel.coverage.recorded
                 + " · 缺证 " + panel.coverage.missing + " · 待核对 " + (panel.coverage.unlinked + panel.coverage.ambiguous)
                 : "暂无逐项标准 · 查看建议记录"
        onClicked: { details.page = panel.coverage.total ? 0 : 1; details.open() }
    }
    Design.WorkbenchDialog {
        id: details
        parent: Overlay.overlay
        centered: true
        title: "项目负责人"
        standardButtons: Dialog.Close
        onOpened: list.positionViewAtBeginning()
        onPageChanged: Qt.callLater(list.positionViewAtBeginning)
        sizeClass: Design.WorkbenchDialog.Wide
        property int page: 0
        readonly property bool historyMode: page === 1
        readonly property bool workMode: page === 2
        readonly property var units: panel.overview?.workPlan || []
        contentItem: ColumnLayout {
            RowLayout {
                Design.WorkbenchTab {
                    text: "验收项 " + (panel.coverage.total || 0)
                    checked: details.page === 0
                    onClicked: details.page = 0
                }
                Design.WorkbenchTab {
                    text: "建议记录 " + panel.history.length
                    checked: details.historyMode
                    onClicked: details.page = 1
                }
                Design.WorkbenchTab {
                    visible: details.units.length > 0
                    text: "任务依赖 " + details.units.length
                    checked: details.workMode
                    onClicked: details.page = 2
                }
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: details.workMode ? "前置任务通过独立复审后放行。全部通过后交回开发整合。" : details.historyMode ? panel.overview?.historyIssue || "最近 100 条建议按时间倒序，相邻相同建议合并显示。建议不代表操作已执行。"
                      : "沿用当前修订的验收标准行号。关联记录只表示有对应证据，签收以原验收入口为准。"
                color: Design.Theme.secondary
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true
                visible: details.page === 0 && !!panel.coverage.report?.task
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                text: "整轮独立评审 · " + (["", "通过", "需返工", "缺证"][panel.coverage.report?.decision || 0] || "待核对")
                      + " · " + panel.person(panel.coverage.report?.task, "")
            }
            Design.InterfaceLabel {
                readonly property var support: panel.overview?.designSupport
                Layout.fillWidth: true
                visible: !!support && details.page === 0
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                text: support ? "设计补充 · " + support.codes.join("、") + " · " + support.requestCount + " 条请求"
                             + "\n交接  " + panel.person(support.parent, "")
                             + "    设计  " + panel.person(support.children.slice(-1)[0], "")
                             + "    复审  " + panel.person(support.reviews.slice(-1)[0], "")
                             + "    续接  " + panel.person(support.continuation, "") : ""
            }
            ListView {
                id: list
                Layout.fillHeight: true
                Layout.fillWidth: true
                clip: true
                spacing: 12
                model: details.workMode ? details.units : details.historyMode ? panel.history : panel.coverage.items || []
                ScrollBar.vertical: ScrollBar {}
                delegate: ColumnLayout {
                    id: row
                    required property var modelData
                    width: list.width - 16
                    // 只跳转当前快照实际关联的任务，原文仍走节点权限核对。
                    readonly property var sources: details.workMode
                        ? (modelData.children || []).concat(modelData.reviews || [])
                        : details.historyMode ? [] : [modelData.producer, modelData.reviewer]
                    Design.InterfaceLabel {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        font.bold: true
                        text: details.workMode ? "#" + row.modelData.id + " · " + row.modelData.code + " · "
                              + (row.modelData.role === 1 ? "需求策划" : "视觉设计") + " · "
                              + panel.workStatus(row.modelData)
                              : details.historyMode ? Qt.formatDateTime(new Date(row.modelData.at), "yyyy-MM-dd hh:mm:ss") + " · " + row.modelData.actor
                               + (row.modelData.times > 1 ? "  × " + row.modelData.times : "")
                             : (row.modelData.code || "第 " + row.modelData.line + " 行") + " · " +
                               ["尚无逐项依据", "有关联记录", "缺少证据", "对应不唯一"][row.modelData.coverage]
                               + (row.modelData.capture ? "  ·  实测组 " + row.modelData.capture.group
                                  + "  ·  预算 " + Math.ceil(row.modelData.capture.estimateMs / 1000) + " 秒" : "")
                    }
                    Design.InterfaceLabel {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        text: details.workMode ? (row.modelData.question ? (["", "提问", "协助", "委派"][row.modelData.kind] + " · " + row.modelData.reason + "\n") : "") + row.modelData.expected + "\n前置任务  " + (row.modelData.needs.join("、") || "无")
                             : details.historyMode ? "" : (panel.lines[row.modelData.line - 1] || "").trim()
                        visible: !!text
                    }
                    Design.InterfaceLabel {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Design.Theme.secondary
                        text: details.workMode ? "交付  " + panel.person(row.modelData.children.slice(-1)[0], "")
                               + "    复审  " + panel.person(row.modelData.reviews.slice(-1)[0], "")
                             : details.historyMode ? row.modelData.reason + "\n" + row.modelData.until
                             : "交付  " + panel.person(row.modelData.producer, row.modelData.plannedProducer) + "     复核  " + panel.person(row.modelData.reviewer, row.modelData.plannedReviewer)
                    }
                    Flow {
                        Layout.fillWidth: true
                        spacing: 6
                        visible: panel.compact && !!children.length
                        Repeater {
                            model: panel.compact ? row.sources.filter(id => panel.tasks.has(id)) : []
                            delegate: Design.DialogAction {
                                required property string modelData
                                text: "查看 " + panel.person(modelData,"")
                                onClicked: { details.close(); panel.taskRequested(modelData) }
                            }
                        }
                    }
                }
                Design.InterfaceLabel {
                    visible: !list.count
                    text: details.historyMode ? "暂无建议记录" : "尚无可核对的验收标准"
                }
            }
        }
    }
}
