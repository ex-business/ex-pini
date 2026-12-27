pragma ComponentBehavior: Bound
import QtQuick
import "EvidenceReceipt.js" as Evidence
import QtQuick.Controls
import "WorkflowGraph.js" as Graph
import QtQuick.Layouts
import ExAgent.App as Design

// 任务回报是交付记录的只读投影，不写入用户消息，也不进入下一轮模型上下文。
ColumnLayout {
    id: feed
    required property var delivery
    // 矮窗口只缩短消息间距，不折叠待办或隐藏未验证状态。
    property bool shortViewport: false
    property Flickable selectionView: null
    property int openReports: 0
    // 署名、摘要和附件以头像右侧为同一基线，极窄视口改用整行阅读。
    readonly property int avatarSize: shortViewport || width < 440 ? 26 : 28
    readonly property int gutter: width < 320 ? 0 : avatarSize + 12
    spacing: shortViewport ? 12 : compact ? 16 : 26
    property bool compact: false
    readonly property var batch: delivery.batch
    readonly property bool terminal: !!batch.deliveryTask
    readonly property var candidates: delivery.rows.filter(t => t.report === 1 && t.hasRun === 1)
        .sort((a,b) => String(b.updatedAt || "").localeCompare(String(a.updatedAt || "")))
    readonly property bool readable: visible && delivery.observing &&
        delivery.controller.currentProjectId === delivery.projectId && !!delivery.batch.id
    property var reports: []
    Design.EvidenceRunDialog {
        id: supplementDialog
        runtime: feed.delivery.runtime
        projectId: feed.delivery.projectId
        onLaunched: run => feed.delivery.refresh()
    }
    Connections {
        target: feed.delivery
        function onIdentityChanged() { supplementDialog.close(); feed.offset = 0; feed.reportIndex = 0 }
    }
    property int offset: 0
    property int reportIndex: 0
    // 先校验权限再计数。每次最多查五条，未读满时可按页继续，不扫描整个批次。
    function refresh() {
        if (!readable) { reports = []; return }
        const result = []
        for (const task of candidates.slice(offset,offset + Graph.reportWindow)) {
            if (delivery.runtime.employeeDocumentVersions(task.member,task.id).some(v => v.id === task.id))
                result.unshift(task)

        }
        if (compact) result.reverse()
        if (JSON.stringify(result) !== JSON.stringify(reports)) {
            reportIndex = 0
            reports = result
        }
    }
    onCandidatesChanged: {
        if (offset >= candidates.length) offset = 0
        Qt.callLater(refresh)
    }
    onOffsetChanged: { reportIndex = 0; refresh() }
    onReadableChanged: if (!readable) reports = []; else Qt.callLater(refresh)
    Component.onCompleted: refresh()
    Timer { interval: 2000; repeat: true; running: feed.readable && feed.candidates.length > 0; onTriggered: feed.refresh() }
    // 只取原文中的短段落，省略 Markdown 标题和代码，不能从“完成”推断验证通过。
    function excerpt(source) {
        // 进度列表只显示可读摘要，完整内容及 JSON 仍从原有授权文档查看。
        // 拆分协议仅在原文里保留，阅读摘要显示本轮拆分结果。
        if (source.trim().startsWith("PINI_WORK_PLAN=")) {
            try {
                const plan = JSON.parse(source.trim().slice("PINI_WORK_PLAN=".length))
                if (Array.isArray(plan)) return plan.length ? Design.UiText.format("已拆分 %1 项任务",[plan.length]) : Design.UiText.get("无需补充任务")
            } catch (err) { /* 格式异常保留原始摘要供排查。 */ }
        }
        const view = Evidence.presentation(source)
        if (view) source = view.heading + " · " + (view.summary || view.fields.filter(row => !row.level)
            .slice(0,3).map(row => row.label).join("、"))
        const lines = source.slice(0,4096).split(/\r?\n/)
        let code = false
        let first = ""
        for (const raw of lines) {
            const s = raw.trim()
            if (/^(```|~~~)/.test(s)) { code = !code; continue }
            if (code || !s || /^(#|\||【|!\[|[-*] |>|<)/.test(s)) continue
            if (!first) first = s
            if (!/^(我会|我将|我先|接下来|I will|I'll)/.test(s)) { first = s; break }
        }
        // 摘录按纯文本展示，链接只保留标题。阅读器、复制及文件校验仍使用原文。
        first = first.replace(/\[([^\]]+)\]\([^)]*\)/g,"$1")
                     .replace(/\*\*([^*]+)\*\*/g,"$1").replace(/\x60([^\x60]+)\x60/g,"$1")
        // 摘要里缩短内部标识，完整编号仍可从原报告读取。
        first = first.replace(/\b([a-f0-9]{8})-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}\b/gi, "#$1")
        // 消息流只保留有界摘要。长文全文和原始 JSON 继续走原任务的授权阅读入口。
        return first.length > 480 ? first.slice(0,480) + "…" : first
    }

    ItemDelegate {
        id: goal
        visible: !!feed.delivery.goal
        Layout.alignment: Qt.AlignRight
        Layout.maximumWidth: Math.min(520,feed.width * 0.82)
        horizontalPadding: 16
        verticalPadding: feed.shortViewport ? 8 : 12
        Accessible.role: Accessible.Button
        Accessible.name: Design.UiText.get("项目目标") + " · " + original.text
        contentItem: Design.InterfaceLabel {
            id: original
            text: {
                // 展示连续的目标摘要，换行和省略由真实可用宽度决定；点击仍读取原文。
                const originalGoal = feed.delivery.goal.trim()
                // 一句话交付的后续目录说明仍在需求原文里，气泡只展示本次用户目标。
                const boundary = "\n本次交付根目录限定为 delivery-" + feed.batch.id + "/，保留所有旧文件。"
                const goalText = originalGoal.endsWith(boundary) ? originalGoal.slice(0, -boundary.length) : originalGoal
                return goalText.length > 512 ? goalText.slice(0,512) + "…" : goalText
            }
            maximumLineCount: 3; wrapMode: Text.Wrap; elide: Text.ElideRight
            textFormat: Text.PlainText; color: Design.Theme.messageInk
            font.pixelSize: Design.Theme.bodySize; lineHeightMode: Text.FixedHeight; lineHeight: Design.Theme.bodyLineHeight
        }
        background: Rectangle {
            radius: Design.Theme.messageRadius
            color: goal.hovered ? Design.Theme.hover : Design.Theme.messageSurface
            border.color: goal.visualFocus ? Design.Theme.accent : "transparent"
        }
        onClicked: feed.delivery.goalRequested()
    }
    // 当前执行来自宿主的实时摘要，不创建员工消息，也不把待核对标记为完成。
    RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: feed.shortViewport ? 4 : 14
        visible: feed.readable && !feed.delivery.reportCount && !!feed.delivery.focusTask && !feed.compact
        spacing: 12
        Design.BrandMark { navigationMark: true; Layout.preferredWidth: 40; Layout.preferredHeight: 40 }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 4
            RowLayout {
                Design.InterfaceLabel { text: "Pini"; font.pixelSize: Design.Theme.bodySize; font.weight: Font.DemiBold; color: Design.Theme.text }
                Design.InterfaceLabel { text: Design.UiText.get("项目助手"); font.pixelSize: Design.Theme.bodySize; color: Design.Theme.secondary }
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: {
                    const d = feed.delivery
                    const task = d.focusTask
                    if (!d.unresolved || !task) return d.summary
                    // 多任务时焦点只代表用户正在查看的条目。待核对的派发仅由宿主决定。
                    if (d.rows.length !== 1 || task.state !== 7)
                        return Design.UiText.get("本批次需要核对。请先查看原执行与回执。")
                    return Design.UiText.format("%1 的「%2」需要核对。请先查看原会话，确认是否已执行。",
                        [d.name(task) || Design.UiText.get("员工"), d.taskLabel(task)])
                }
                color: Design.Theme.text
                textFormat: Text.PlainText
                font.pixelSize: Design.Theme.bodySize
                wrapMode: Text.Wrap
            }
        }
        Design.DialogAction {
            quiet: true
            visible: feed.width >= 480 && !!feed.delivery.focusTask?.hasRun &&
                (!feed.delivery.unresolved || (feed.delivery.rows.length === 1 && feed.delivery.focusTask.state === 7))
            text: Design.UiText.get("查看会话")
            palette.windowText: Design.Theme.accent
            onClicked: if (feed.delivery.focusTask) feed.delivery.inspect(feed.delivery.focusTask.id, false)
        }
    }
    RowLayout {
        Layout.fillWidth: true; Layout.minimumWidth: 0
        visible: feed.readable && feed.delivery.reportCount > 0 && !feed.delivery.showingProgress
        Design.DialogAction {
            quiet: true; leftPadding: 0; palette.windowText: Design.Theme.accent
            text: Design.UiText.get(feed.delivery.showingProgress ? "收起进度" : "查看进度")
            onClicked: feed.delivery.progressRequested()
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true; Layout.minimumWidth: 0
            text: Design.UiText.format("已完成 %1 项",[feed.delivery.rows.filter(t => t.state === 4).length])
            color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize; elide: Text.ElideRight
        }
    }
    component CopyExcerpt: Design.DialogAction {
        required property var reportRow
        quiet: true; implicitHeight: 26
        text: summaryCopied.running ? "已复制" : "复制摘要"
        palette.windowText: Design.Theme.secondary
        onClicked: {
            if (!reportRow.confirmQuote()) return
            feed.delivery.controller.copyText(reportRow.quote)
            summaryCopied.restart()
        }
        Timer { id: summaryCopied; interval: 1400 }
    }
    // 从目标下方直接定位历史，不必先滚到长报告底部逐页翻找。
    Design.DialogSelect {
        id: historyRange
        visible: feed.readable && feed.candidates.length > Graph.reportWindow
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        model: Graph.reportRanges(feed.candidates.length, Design.UiText.get("最近更新"))
        currentIndex: Math.floor(feed.offset / Graph.reportWindow)
        onActivated: index => feed.offset = index * Graph.reportWindow
        onModelChanged: Qt.callLater(() => {
            historyRange.currentIndex = Qt.binding(() => Math.floor(feed.offset / Graph.reportWindow))
        })
    }
    Design.DialogSelect {
        visible: feed.compact && feed.readable && feed.reports.length > 1
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        model: feed.compact ? feed.reports.map((r,i) => (i + 1) + " · " + r.title) : []
        currentIndex: feed.reportIndex
        onActivated: index => feed.reportIndex = index
    }
    readonly property var displayed: !readable ? [] : compact ? reports.slice(reportIndex, reportIndex+1) : reports
    Repeater {
        model: feed.displayed
        delegate: ColumnLayout {
            id: row
            required property int index
            required property var modelData
            readonly property bool finalCheck: modelData.id === feed.batch.deliveryTask
            readonly property string role: feed.delivery.role(modelData)
            readonly property string employee: feed.delivery.name(modelData)
            property var receipt: null
            property var verification: ({})
            // 子批次结束后原任务本身不变，单独刷新原卡片的缺项，不重建消息流。
            readonly property string followups: JSON.stringify(feed.delivery.batch.supplements || [])
            onFollowupsChanged: Qt.callLater(reload)
            property string quote: ""
            property string quoteDigest: ""
            property bool expandedQuote: false
            readonly property string shownQuote: expandedQuote || quote.length <= 108 ? quote : quote.slice(0,108) + "…"
            onQuoteChanged: expandedQuote = false
            // 宽栏把复制入口收在署名行，短消息不再为单个操作留出一整行。
            readonly property bool showCopyBelow: width < 520
            readonly property bool inlineArtifact: allowed && !finalCheck && !artifact.card
            property int files: 0
            property bool allowed: false
            spacing: feed.shortViewport ? 4 : 6
            Layout.fillWidth: true
            // 只保存授权后的短摘录；切离项目或撤权时不得保留上一位员工的正文。
            function reload() {
                const d = feed.delivery
                const source = feed.readable ? d.runtime.workflowGraphTaskDetails(d.batch.id,modelData.id) : null
                const doc = source?.document
                allowed = !!doc?.digest && doc.id === modelData.id &&
                    source.task?.memberId === modelData.member && source.task?.project === d.projectId
                quoteDigest = allowed ? doc.digest : ""
                receipt = allowed ? Evidence.read(doc.source) : null
                verification = allowed ? (source.verification || {}) : ({})
                quote = allowed ? feed.excerpt(receipt ? receipt.summary : (doc.source || "")) : ""
                files = allowed ? (doc.outputs?.items?.length || 0) : 0
            }
            // 展开和复制都可能读到折叠区以外的文字，先核对当前权限与原文版本。
            function confirmQuote() {
                const before = quote
                const digest = quoteDigest
                reload()
                return feed.readable && allowed && !!quote && quote === before && digest === quoteDigest
            }
            Component.onCompleted: reload()
            // 文档失效时隐藏该条汇报，不泄露员工及文档内容。
            visible: allowed
            // 让头像、署名和缩进区分连续汇报，避免分隔线与正文表格混在一起。
            ItemDelegate {
                id: author
                readonly property bool inlineModel: width >= 440 && !!row.modelData.actualModel &&
                    !row.modelData.startRetries && (!row.modelData.model || row.modelData.actualModel === row.modelData.model)
                visible: row.allowed
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: feed.avatarSize; padding: 0
                Accessible.role: Accessible.Button
                Accessible.name: [Design.UiText.get("打开员工会话"), row.employee, row.modelData.title].join(" · ")
                background: Rectangle { radius: Design.Theme.controlRadius; color: author.hovered || author.visualFocus ? Design.Theme.hover : "transparent" }
                contentItem: RowLayout {
                    spacing: 12
                    Design.ThreadAvatar {
                        implicitWidth: feed.avatarSize; implicitHeight: feed.avatarSize
                        employee: row.employee
                        waiting: row.finalCheck && feed.delivery.gates.length > 0
                        verified: row.modelData.state === 4 && !!row.modelData.treeState
                    }
                    Design.InterfaceLabel {
                        text: row.employee; font.pixelSize: Design.Theme.bodySize; font.weight: Font.DemiBold
                        Layout.maximumWidth: Math.max(48,feed.width*0.28)
                        textFormat: Text.PlainText; elide: Text.ElideRight; color: Design.Theme.text
                    }
                    Design.InterfaceLabel {
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        Layout.leftMargin: 2
                        text: row.role !== row.employee ? row.role : ""; font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
                        textFormat: Text.PlainText; elide: Text.ElideRight
                    }
                    Design.InterfaceLabel {
                        visible: author.inlineModel
                        Layout.maximumWidth: author.width * 0.32
                        text: row.modelData.actualModel || ""
                        font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
                        textFormat: Text.PlainText; elide: Text.ElideRight
                    }
                    Design.InterfaceLabel {
                        // updatedAt 是报告记录的更新时间，不能展示为模型开始时间。
                        visible: author.width >= 350 && Number.isFinite(Date.parse(row.modelData.updatedAt || ""))
                        text: visible ? Qt.formatDateTime(new Date(row.modelData.updatedAt), "MM-dd hh:mm") : ""
                        font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
                    }
                    CopyExcerpt { reportRow: row; visible: !row.showCopyBelow && !!row.quote }
                }
                onClicked: feed.delivery.inspect(row.modelData.id,false)
            }
            Design.SelectableText {
                Layout.leftMargin: feed.gutter; Layout.fillWidth: true; Layout.minimumWidth: 0
                // 只对手动展开和收起做补间，轮询刷新不追逐正文高度。
                Layout.preferredHeight: implicitHeight
                Design.DisclosureHeight on Layout.preferredHeight { id: quoteMotion; manual: true; longDocument: true }
                clip: quoteMotion.running
                // 摘录来自员工正文，仅使用本地排版标记，正文不解释为 HTML。
                visible: !!row.quote
                textFormat: TextEdit.RichText
                text: '<p style="margin:0;line-height:' + Design.Theme.bodyLineHeight + 'px">' + row.shownQuote.replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;") + '</p>'
                font.pixelSize: Design.Theme.bodySize; color: Design.Theme.text
                fixedViewport: true
                selectionView: feed.selectionView
            }
            // 普通成果和摘要操作同行，窄栏自动换行。卡片和终审入口仍按原规则显示。
            Flow {
                id: actions
                Layout.fillWidth: true; Layout.minimumWidth: 0
                Layout.leftMargin: feed.gutter
                spacing: 16
                visible: row.inlineArtifact || row.quote.length > 108 || (row.showCopyBelow && !!row.quote)
                ItemDelegate {
                    id: openArtifact
                    visible: row.inlineArtifact
                    horizontalPadding: 0; verticalPadding: 4
                    implicitHeight: Design.Theme.dialogButtonHeight
                    width: Math.min(implicitWidth, actions.width)
                    // 标题来自任务原文，按纯文本显示，保留 & 等字符。
                    contentItem: Design.InterfaceLabel {
                        text: feed.delivery.taskLabel(row.modelData)
                        textFormat: Text.PlainText; elide: Text.ElideRight
                        font.pixelSize: Design.Theme.bodySize; color: Design.Theme.accent
                    }
                    background: Rectangle {
                        radius: Design.Theme.controlRadius
                        color: openArtifact.hovered ? Design.Theme.hover : "transparent"
                        border.color: openArtifact.visualFocus ? Design.Theme.accent : "transparent"
                    }
                    Accessible.name: Design.UiText.get("查看成果") + " · " + row.modelData.title
                    onClicked: feed.delivery.inspect(row.modelData.id,true)
                }
                Design.DialogAction {
                    id: expand
                    visible: row.quote.length > 108
                    quiet: true; leftPadding: 0
                    palette.windowText: Design.Theme.secondary
                    text: row.expandedQuote ? "收起摘要" : "展开摘要"
                    onClicked: {
                        if (!row.expandedQuote && !row.confirmQuote()) return
                        quoteMotion.arm()
                        row.expandedQuote = !row.expandedQuote
                    }
                }
                CopyExcerpt {
                    id: copyBelow
                    visible: row.showCopyBelow && !!row.quote
                    reportRow: row
                    leftPadding: 0
                    implicitHeight: Design.Theme.dialogButtonHeight
                }
            }
            Design.InterfaceLabel {
                Layout.leftMargin: feed.gutter; Layout.fillWidth: true
                visible: !!text && !author.inlineModel; font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
                textFormat: Text.PlainText; wrapMode: Text.Wrap
                text: {
                    const t = row.modelData
                    const model = t.actualModel || (t.model ? Design.UiText.get("配置模型") + " · " + t.model : "")
                    const reason = t.startRetries > 1 && t.actualModel && t.actualModel !== t.model ? "启动超时后接力" : t.startRetries ? "启动超时后恢复" :
                        t.actualModel && t.model && t.model !== t.actualModel ? "引擎返回模型与配置不同" : ""
                    return [model,reason ? Design.UiText.get(reason) : ""].filter(Boolean).join(" · ")
                }
            }
            // 组合报告和文件只定位这一轮授权成果。审批仍须在原参与会话里明确确认。
            Rectangle {
                Layout.leftMargin: feed.gutter; Layout.minimumWidth: 0; Layout.fillWidth: true
                visible: row.allowed && row.finalCheck
                radius: Design.Theme.messageRadius
                color: Design.Theme.background
                border.color: Design.Theme.border
                implicitHeight: bundle.implicitHeight + 20
                GridLayout {
                    id: bundle
                    anchors.centerIn: parent
                    width: Math.max(0,parent.width - 24)
                    columns: width >= 450 ? 2 : 1
                    RowLayout {
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        spacing: 10
                        Design.Icon { name: "file" }
                        ColumnLayout {
                            Layout.fillWidth: true; Layout.minimumWidth: 0
                            spacing: 4
                            Design.InterfaceLabel {
                                Layout.fillWidth: true; Layout.minimumWidth: 0
                                text: [Design.UiText.get("组合交付"),feed.batch.deliveryVersion?.slice(0,8)].filter(Boolean).join("  ·  ")
                                textFormat: Text.PlainText; elide: Text.ElideRight
                                font.weight: Font.Medium; font.pixelSize: Design.Theme.bodySize; color: Design.Theme.text
                            }
                            Design.InterfaceLabel {
                                Layout.fillWidth: true; Layout.minimumWidth: 0
                                text: [row.employee,row.role !== row.employee ? row.role : ""].filter(Boolean).join("  ·  ")
                                textFormat: Text.PlainText; elide: Text.ElideRight
                                font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
                            }
                        }
                    }
                    RowLayout {
                        spacing: 2
                        Design.DialogAction {
                            quiet: true; palette.windowText: Design.Theme.accent
                            text: Design.UiText.get("验收报告")
                            onClicked: feed.delivery.inspect(row.modelData.id,true)
                        }
                        Design.DialogAction {
                            quiet: true; palette.windowText: Design.Theme.accent
                            text: Design.UiText.get("交付文件")
                            onClicked: feed.delivery.filesRequested()
                        }
                    }
                }
            }
            // 附件和正文共用授权文档入口，封面保留文件数。结构化评审仍突出结论和证据。
            Design.ConversationDocumentCard {
                id: latestDocument
                Layout.leftMargin: feed.gutter
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: row.allowed && !row.finalCheck && !row.receipt && artifact.card && !feed.compact && feed.width >= 460
                featured: true
                text: feed.delivery.taskLabel(row.modelData)
                subtitle: [row.employee, row.files ? Design.UiText.format("交付文件 %1",[row.files]) : "",
                           feed.delivery.sourceLabel].filter(Boolean).join("  ·  ")
                onClicked: feed.delivery.inspect(row.modelData.id, true)
            }
            ItemDelegate {
                id: artifact
                // 普通成果用行内入口，最后一份保留文件卡片。所有入口仍按原任务读取。
                readonly property bool card: feed.delivery.selectedTask === row.modelData.id ||
                    (!feed.terminal && (feed.compact || row.modelData.id === feed.reports[feed.reports.length-1]?.id))
                Layout.fillWidth: true; Layout.minimumWidth: 0; Layout.leftMargin: feed.gutter
                Layout.maximumWidth: Math.max(0,feed.width - feed.gutter)
                implicitHeight: 60; horizontalPadding: 12; verticalPadding: 4
                visible: row.allowed && !row.finalCheck && card && !latestDocument.visible
                highlighted: feed.delivery.selectedTask === row.modelData.id
                Accessible.role: Accessible.Button
                Accessible.name: Design.UiText.get("查看成果") + " · " + row.modelData.title
                contentItem: RowLayout {
                    spacing: 12
                    Design.Icon { name: "file"; color: artifact.highlighted ? Design.Theme.accent : Design.Theme.secondary }
                    Design.InterfaceLabel {
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        text: feed.delivery.taskLabel(row.modelData)
                        textFormat: Text.PlainText; elide: Text.ElideRight
                        font.pixelSize: Design.Theme.bodySize; color: Design.Theme.text
                    }
                    Design.InterfaceLabel {
                        text: Design.UiText.format("交付文件 %1",[row.files])
                        visible: row.files > 0 && artifact.width > 300
                        font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
                    }
                    Design.Icon { name: "right"; color: Design.Theme.secondary }
                }
                background: Rectangle {
                    radius: Design.Theme.messageRadius; border.color: artifact.highlighted || artifact.visualFocus ? Design.Theme.accent : Design.Theme.border
                    color: artifact.highlighted ? Design.Theme.selected : artifact.hovered ? Design.Theme.hover : Design.Theme.background
                }
                onClicked: feed.delivery.inspect(row.modelData.id,true)
            }
            // 先给出判断入口，再展开验证依据，避免长报告把决策按钮挤出首屏。
            Decision {
                attachedToReport: row.finalCheck
            }
            Design.DeliveryEvidence {
                Layout.leftMargin: feed.gutter; Layout.fillWidth: true; Layout.minimumWidth: 0
                // 文档产出不等于验收。保留终审、历史版本、补验记录和全部结构化回执。
                visible: row.allowed && (row.finalCheck || !!row.receipt || hasDetails ||
                    (artifact.card && (feed.terminal || historical || !!feed.batch.deliveryOutcome)))
                condensed: feed.terminal
                selectionView: feed.selectionView
                onExpandedChanged: feed.openReports += expanded ? 1 : -1
                Component.onDestruction: if (expanded && feed) feed.openReports--
                delivery: feed.delivery
                task: row.modelData
                evidence: row.receipt
                verification: row.verification
                onSupplement: {
                    const d = feed.delivery
                    supplementDialog.show({workflow:d.batch.id,id:row.modelData.id,title:d.taskLabel(row.modelData),
                        sourceLabel:d.sourceLabel, missing:row.verification.missing || row.receipt.missing, pin:row.verification.version || ""})
                }
            }
        }
    }
    Design.DialogAction {
        // 终审报告撤权或不在当前页时，其他员工已授权的交付文件仍能逐项查看。
        visible: feed.readable && feed.terminal && !feed.reports.some(t => t.id === feed.batch.deliveryTask)
        text: Design.UiText.get("交付文件索引")
        quiet: true
        onClicked: feed.delivery.filesRequested()
    }
    // 终审报告在其他页或者不可读时，保留原有的人工参与路径。
    Decision {
        attachedToReport: !feed.displayed.some(t => t.id === feed.batch.deliveryTask)
    }
    component Decision: ColumnLayout {
        id: gate
        required property bool attachedToReport
        readonly property var pending: feed.delivery.gates.length === 1 ? feed.delivery.gates[0] : null
        readonly property string identity: [feed.delivery.identity,feed.batch.id,pending?.id,pending?.reportTask].join("/")
        readonly property bool current: feed.readable && !!pending && !feed.batch.sourceLock &&
            feed.batch.latestRevision === feed.delivery.revision && feed.delivery.runtime.writable
        readonly property bool permitted: current && !!pending.reviewer && feed.reports.some(t => t.id === pending.reportTask)
        property string confirming: ""
        property string failure: ""
        onIdentityChanged: { confirming = ""; failure = "" }
        onVisibleChanged: if (!visible) confirming = ""
        Layout.fillWidth: true; Layout.minimumWidth: 0; Layout.leftMargin: feed.gutter
        visible: attachedToReport && feed.readable && feed.offset === 0 && feed.delivery.gates.length > 0 &&
            !feed.delivery.attention && !feed.delivery.unresolved
        function decide() {
            const captured = identity
            if (!confirming) { confirming = captured; return }
            // 两次操作之间可能切换了版本或撤权。提交前重新确认令牌和当前可读任职。
            const d = feed.delivery
            d.refresh()
            if (!permitted || identity !== captured || confirming !== captured) { confirming = ""; return }
            const contexts = d.runtime.graphParticipationContexts(feed.batch.id,pending.id)
            if (!permitted || identity !== captured || confirming !== captured || !contexts.some(c => c.binding === pending.reviewer)) {
                confirming = ""; failure = Design.UiText.get("当前没有可读取此节点成果的员工，请先检查团队授权。"); return
            }
            confirming = ""
            if (!d.runtime.workflowGraphAction(feed.batch.id,4,pending.id)) failure = d.runtime.error
            d.refresh()
        }
        GridLayout {
            Layout.fillWidth: true
            columns: width < 390 ? 1 : 2
            Design.InterfaceLabel {
                Layout.fillWidth: true; Layout.minimumWidth: 0
                text: gate.failure ? Design.UiText.error(gate.failure) : feed.delivery.phase
                color: gate.failure ? Design.Theme.danger : Design.Theme.secondary
                font.pixelSize: Design.Theme.bodySize; wrapMode: Text.Wrap; textFormat: Text.PlainText
            }
            RowLayout {
                Design.DialogAction {
                    quiet: true
                    text: Design.UiText.get(gate.confirming ? "取消" : gate.permitted ? "提出意见" : "查看进度")
                    onClicked: {
                        if (gate.confirming) { gate.confirming = ""; return }
                        if (!gate.permitted) { feed.delivery.progressRequested(); return }
                        feed.delivery.feedbackRequested(gate.pending.reviewer)
                    }
                }
                Design.DialogAction {
                    visible: gate.permitted && (!gate.pending.purpose || feed.batch.deliveryDecision === 1)
                    primary: true
                    text: Design.UiText.get(gate.confirming ? "确认通过" : gate.pending?.purpose ? "确认交付" : "批准流程")
                    onClicked: gate.decide()
                }
            }
        }
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true; Layout.leftMargin: feed.gutter
        visible: feed.readable && !!feed.batch.autoDecision && !feed.offset
        textFormat: Text.PlainText; wrapMode: Text.Wrap; font.pixelSize: Design.Theme.bodySize
        color: feed.batch.autoDecision === 4 ? Design.Theme.secondary : Design.Theme.warning
        text: feed.batch.autoDecision === 4 ? Design.UiText.get("只读验证通过，已自动验收") + " · " + (feed.batch.deliveryVersion || "").slice(0,8)
            : feed.batch.autoDecision === 5 ? Design.UiText.error(feed.batch.detail) : ""
    }
    // 仅展示本批次人工节点的真实通过事件。查看记录不重复提交决定。
    ColumnLayout {
        id: confirmations
        visible: feed.readable && feed.delivery.batch.approvedCount > 0 && feed.offset === 0
            && (!feed.compact || feed.reportIndex === 0)
        Layout.fillWidth: true; Layout.minimumWidth: 0; Layout.leftMargin: feed.gutter
        property bool opened: false
        readonly property string runId: feed.delivery.batch.id || ""
        onRunIdChanged: opened = false
        onVisibleChanged: if (!visible) opened = false
        readonly property var events: {
            if (!approvalBody.displayed || !visible) return []
            const count = feed.delivery.batch.approvedCount
            const run = feed.delivery.runtime.workflowGraphRunDetails(runId)
            if (!count || run.project !== feed.delivery.projectId || run.id !== runId) return []
            const names = new Map((run.graph?.nodes || []).filter(n=>n.kind===5 && n.purpose!==2).map(n=>[n.id,n.name]))
            return (run.history || []).filter(e=>e.state===4 && names.has(e.node))
                .map(e=>names.get(e.node) + "  ·  " + Qt.formatDateTime(new Date(e.at),"yyyy-MM-dd hh:mm:ss"))
        }
        RowLayout {
            Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 12
            Design.InterfaceLabel {
                Layout.minimumWidth: 0
                text: Design.UiText.format("已有 %1 次审批通过",[feed.delivery.batch.approvedCount || 0]); elide: Text.ElideRight
                font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
            }
            Design.DialogAction {
                quiet: true
                text: Design.UiText.get(confirmations.opened ? "收起审批记录" : "查看审批记录")
                onClicked: confirmations.opened = !confirmations.opened
            }
            Item { Layout.fillWidth: true }
        }
        Design.RevealSection {
            id: approvalBody
            expanded: confirmations.opened
            available: confirmations.visible
            contentKey: confirmations.runId
            Repeater {
                model: confirmations.events
                delegate: Design.InterfaceLabel {
                    required property string modelData
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    text: modelData; textFormat: Text.PlainText; wrapMode: Text.Wrap
                    font.pixelSize: Design.Theme.bodySize; color: Design.Theme.text
                }
            }
            Design.InterfaceLabel {
                visible: confirmations.opened && !confirmations.events.length
                text: Design.UiText.get("审批记录当前不可用")
                color: Design.Theme.warning; font.pixelSize: Design.Theme.captionSize
            }
        }
    }
    Repeater {
        model: feed.delivery.batch.supplements || []
        delegate: Design.DialogAction {
            required property var modelData
            Layout.maximumWidth: feed.width
            quiet: true
            text: Design.UiText.format("查看补证 · %1 · 批次 #%2 · %3",[
                modelData.sourceTitle.slice(0,24), modelData.id.slice(0,8),
                Design.UiText.get(modelData.approvalCount > 0 ? "待审批" : Graph.runLabel(modelData))])
            onClicked: feed.delivery.flowRequested(modelData.id)
        }
    }
}
