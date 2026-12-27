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
    signal positionRequested(Item target)
    signal readingStarted()
    // 列表和对话头各有独立视口，按任务标识和实际坐标定位，不按员工姓名或标题猜测。
    function positionIn(view, target) {
        if (!view || !target || !readable) return
        view.cancelFlick()
        const top = target.mapToItem(view.contentItem,0,0).y - 12
        const end = view.originY + view.contentHeight - view.height
        scrollTo(view, Math.max(view.originY, Math.min(end,top)))
    }
    function stopPositioning() {
        reportScroll.stop()
        pendingLocation = ""
    }
    function scrollTo(view, dest) {
        reportScroll.stop()
        const delta = dest - view.contentY
        if (!Design.Theme.motionEnabled || !Design.InteractionMotion.allowed || Math.abs(delta) < 3) {
            view.contentY = dest
            return
        }
        // 长跳转只呈现目标附近的短距离过渡，连续点击时从当前位置接续。
        const span = Math.min(view.height * 0.65, 360)
        reportScroll.target = view
        reportScroll.from = dest - Math.max(-span, Math.min(span,delta))
        reportScroll.to = dest
        reportScroll.start()
    }
    NumberAnimation {
        id: reportScroll
        property: "contentY"
        duration: Design.Theme.disclosureDuration
        easing.type: Easing.OutCubic
    }
    Design.MotionRegistration { running: reportScroll.running }
    Connections {
        target: feed.selectionView || (reportScroll.target as Flickable)
        function onMovementStarted() { feed.stopPositioning() }
    }
    readonly property bool loadingReports: fill.running
    property string pendingLocation: ""
    function locate(task) {
        reportScroll.stop()
        pendingLocation = readable && (reports.some(t => t.id === task) ||
            (liveRow.visible && liveRow.task?.id === task)) ? task : ""
        positionTimer.restart()
    }
    Timer { id: positionTimer; interval: 0; onTriggered: feed.positionSelected() }
    function positionSelected() {
        if (!readable || !pendingLocation || delivery.selectedTask !== pendingLocation) return
        if (liveRow.visible && liveRow.task?.id === pendingLocation) {
            pendingLocation = ""
            positionRequested(liveRow)
            return
        }
        const i = reports.findIndex(t => t.id === pendingLocation)
        const rowItem = i < 0 ? null : reportRows.itemAt(i)
        if (rowItem && rowItem.visible && rowItem.modelData.id === pendingLocation) {
            pendingLocation = ""
            positionRequested(rowItem)
        }
    }
    // 署名、摘要和附件以头像右侧为同一基线，极窄视口改用整行阅读。
    readonly property int avatarSize: shortViewport || width < 440 ? 26 : 28
    readonly property int gutter: width < 320 ? 0 : avatarSize + 12
    spacing: shortViewport ? 12 : compact ? 16 : 26
    property bool compact: false
    readonly property var batch: delivery.batch
    readonly property bool terminal: !!batch.deliveryTask
    readonly property var candidates: delivery.rows.filter(t => t.report === 1 && t.hasRun === 1)
        .sort((a,b) => String(a.updatedAt || "").localeCompare(String(b.updatedAt || "")))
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
        function onLocateReport(task) { feed.locate(task) }
        function onIdentityChanged() { supplementDialog.close(); feed.resetReports() }
    }
    ListModel { id: stream }
    // 新任务更新时保持手动阅读位置，切换批次不能延续上一批的滚动。
    function resetReports() {
        reportScroll.stop()
        pendingLocation = ""
        fill.stop()
        stream.clear()
        reports = []
    }
    // 详情偶发失败不一定改变索引。复用本轮权限核对，限制单轮读取量，避免持续故障阻塞界面。
    function retryDetails(ids) {
        const now = Date.now()
        let budget = 2
        for (let i = 0; i < reportRows.count && budget > 0; ++i) {
            const item = reportRows.itemAt(i)
            if (!item || !item.retryAt || item.retryAt > now || !ids.has(item.modelData.id)) continue
            --budget
            item.reload()
        }
    }
    // 用任务标识保留既有消息的选区、展开状态和滚动位置。撤权立即剔除，新消息分帧挂载。
    function refresh() {
        if (!readable) { resetReports(); return }
        const service = delivery.runtime
        const ids = new Set()
        if (typeof service.readableReportTasks === "function") {
            const owners = {}
            for (const task of candidates) owners[task.id] = task.member
            for (const id of service.readableReportTasks(delivery.projectId,batch.id,owners)) ids.add(id)
        } else {
            // 桌面宿主可独立于窗口存活。旧宿主仍按原有版本入口逐项核验，绝不以报告标志代替授权。
            for (const task of candidates) {
                if (service.employeeDocumentVersions(task.member,task.id).some(v => v.id === task.id))
                    ids.add(task.id)
            }
        }
        const result = candidates.filter(task => ids.has(task.id))
        retryDetails(ids)
        if (JSON.stringify(result) === JSON.stringify(reports)) return
        reports = result
        if (!ids.has(pendingLocation)) pendingLocation = ""
        for (let i = stream.count - 1; i >= 0; --i)
            if (!ids.has(stream.get(i).taskId)) stream.remove(i)
        fill.cursor = 0
        fill.restart()
    }
    Timer {
        id: fill
        interval: 16
        repeat: true
        property int cursor: 0
        onTriggered: {
            if (!feed.readable) { stop(); return }
            // 每帧至多创建两条正文；新批次或更新打断时从当前授权序列重新对齐。
            let budget = 2
            while (cursor < feed.reports.length && budget > 0) {
                const task = feed.reports[cursor]
                const record = JSON.stringify(task)
                if (cursor >= stream.count || stream.get(cursor).taskId !== task.id) {
                    let previous = cursor + 1
                    while (previous < stream.count && stream.get(previous).taskId !== task.id) ++previous
                    if (previous < stream.count) stream.move(previous,cursor,1)
                    else {
                        stream.insert(cursor,{taskId:task.id, record:record})
                        --budget
                    }
                }
                if (stream.get(cursor).record !== record) stream.setProperty(cursor,"record",record)
                ++cursor
            }
            if (cursor >= feed.reports.length) stop()
            if (feed.pendingLocation) positionTimer.restart()
        }
    }
    readonly property string runKey: batch.id || ""
    onRunKeyChanged: {
        if (reports.length) resetReports()
        recheck.restart()
    }
    onCandidatesChanged: recheck.restart()
    onReadableChanged: if (!readable) resetReports(); else recheck.restart()
    // 使用随消息流一起销毁的计时器，避免跨项目切换后旧页面的延迟回调再次读取报告。
    Timer { id: recheck; interval: 0; onTriggered: feed.refresh() }
    Component.onCompleted: recheck.restart()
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
        // 协作首行用于匹配问题，摘要展示正文；需要用户裁决时保留明确提示。
        const marker = /^\s*PINI_(REPLY|CONFLICT)=[a-f0-9]{32}[ \t]*(?:\r?\n|$)/i.exec(source)
        if (marker) source = source.slice(marker[0].length)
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
            // 文档的版本和节点经常位于正文之前，优先摘录业务段落；纯元数据仍保留首行。
            if (/^\*\*(需求版本|设计版本|文档版本|当前节点|交付状态|关联需求|所属项目|任务编号|原任务|关联评审|整改范围)[:：]?\*\*(?:\s|[:：]|$)/.test(s)) continue
            if (!/^(我会|我将|我先|接下来|I will|I'll)/.test(s)) { first = s; break }
        }
        // 摘录按纯文本展示，链接只保留标题。阅读器、复制及文件校验仍使用原文。
        first = first.replace(/\[([^\]]+)\]\([^)]*\)/g,"$1")
                     .replace(/\*\*([^*]+)\*\*/g,"$1").replace(/\x60([^\x60]+)\x60/g,"$1")
        // 摘要里缩短内部标识，完整编号仍可从原报告读取。
        first = first.replace(/\b([a-f0-9]{8})-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}\b/gi, "#$1")
        if (marker && marker[1].toUpperCase() === "CONFLICT")
            first = Design.UiText.get("待用户裁决") + (first ? " · " + first : "")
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
                // 自定义验收标准会把默认约束追加到目录后。只折叠宿主生成的完整尾注。
                const policy = "\n按项目绑定流程逐项独立评审、隔离浏览器真实操作、复验本批成果，最终由用户签收。禁止故障模拟、员工取证脚本、单元测试、提交和发布。"
                const suffix = boundary + policy
                let goalText = originalGoal.endsWith(suffix) ? originalGoal.slice(0, -suffix.length) :
                    originalGoal.endsWith(boundary) ? originalGoal.slice(0, -boundary.length) : originalGoal
                // 新旧正文均保留在详情里，仅在当前批次的目录和完整编号指令同时匹配时折叠。
                const prefix = boundary + "仅本地离线交付，禁止故障模拟、员工取证脚本、单元测试、提交和发布。\n本批拆分、协作、取证和验收只用以下编号："
                const end = "。code 必须逐字选用其中一项，不使用模板示例、章节序号或其他编号。"
                const pos = originalGoal.lastIndexOf(prefix)
                if (pos > 0 && originalGoal.endsWith(end)) {
                    const codes = originalGoal.slice(pos + prefix.length, -end.length)
                    if (codes.split("、").every(code => /^[A-Z]{1,12}[0-9]+([-–][0-9]+)*$/.test(code))) {
                        goalText = originalGoal.slice(0, pos)
                        if (goalText.endsWith(policy)) goalText = goalText.slice(0, -policy.length)
                    }
                }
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
    Repeater {
        id: reportRows
        model: stream
        delegate: ColumnLayout {
            id: row
            required property int index
            required property string record
            readonly property var modelData: JSON.parse(record)
            property int failures: 0
            property double retryAt: 0
            property bool initialized: false
            onRecordChanged: if (initialized) {
                failures = 0
                retryAt = 0
                refreshRow.restart()
            }
            Timer { id: refreshRow; interval: 0; onTriggered: row.reload() }
            readonly property bool finalCheck: modelData.id === feed.batch.deliveryTask
            readonly property string role: feed.delivery.role(modelData)
            readonly property string employee: feed.delivery.name(modelData)
            property var receipt: null
            property var verification: ({})
            // 子批次结束后原任务本身不变，单独刷新原卡片的缺项，不重建消息流。
            readonly property string followups: JSON.stringify(feed.delivery.batch.supplements || [])
            onFollowupsChanged: if (allowed) refreshRow.restart()
            property string quote: ""
            property string quoteDigest: ""
            property bool expandedQuote: false
            // 授权内容变化直接回到短摘要，不将新版正文带进上一版的收起动画。
            onQuoteChanged: {
                expandedQuote = false
                if (travel && travel.running) travel.complete()
            }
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
                const run = d.batch.id
                const source = feed.readable ? d.runtime.workflowGraphTaskDetails(run,modelData.id) : null
                const doc = source?.document
                allowed = feed.readable && run === d.batch.id && !!doc?.digest && doc.id === modelData.id &&
                    source.task?.memberId === modelData.member && source.task?.project === d.projectId
                // 首次失败后依次等待至少 2、4、8 秒；失败期间清空正文，不重放任何用户操作。
                failures = allowed ? 0 : failures + 1
                retryAt = !allowed && failures <= 3 ? Date.now() + 2000 * Math.pow(2, failures - 1) : 0
                quoteDigest = allowed ? doc.digest : ""
                receipt = allowed ? Evidence.read(doc.source) : null
                verification = allowed ? (source.verification || {}) : ({})
                quote = allowed ? feed.excerpt(receipt ? receipt.summary : (doc.source || "")) : ""
                files = allowed ? (doc.outputs?.items?.length || 0) : 0
                if (allowed && feed.pendingLocation === modelData.id) positionTimer.restart()
            }
            // 展开和复制都可能读到折叠区以外的文字，先核对当前权限与原文版本。
            function confirmQuote() {
                const before = quote
                const digest = quoteDigest
                reload()
                return feed.readable && allowed && !!quote && quote === before && digest === quoteDigest
            }
            Component.onCompleted: { initialized = true; reload() }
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
                background: Rectangle {
                    radius: Design.Theme.controlRadius
                    color: Design.Theme.hover
                    opacity: author.visualFocus || feed.delivery.selectedTask === row.modelData.id ? 1 : author.hovered ? 0.65 : 0
                    Behavior on opacity {
                        enabled: excerptBox.canAnimate
                        NumberAnimation { duration: Design.Theme.pressDuration; easing.type: Easing.OutQuad }
                    }
                }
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
            Item {
                id: excerptBox
                Layout.leftMargin: feed.gutter; Layout.fillWidth: true; Layout.minimumWidth: 0
                visible: !!row.quote
                // 同一份正文保留选择能力。收起到末帧再截断，避免全文提前消失、留出大片空白。
                readonly property bool canAnimate: Design.Theme.motionEnabled && Design.InteractionMotion.allowed
                property real progress: row.expandedQuote ? 1 : 0
                readonly property bool showingFull: row.expandedQuote || progress > 0
                readonly property string preview: row.quote.length > 108 ? row.quote.slice(0,108) + "…" : row.quote
                function paragraph(value) {
                    return '<p style="margin:0;line-height:' + Design.Theme.bodyLineHeight + 'px">' +
                        value.replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;") + '</p>'
                }
                implicitHeight: !showingFull || progress >= 1 ? quoteText.implicitHeight :
                    Math.round(measure.implicitHeight * (1-progress) + quoteText.implicitHeight * progress)
                clip: showingFull && progress < 1
                Behavior on progress {
                    enabled: excerptBox.canAnimate && row.allowed
                    NumberAnimation {
                        id: travel
                        duration: Design.Theme.disclosureDuration
                        easing.type: Easing.InOutQuad
                    }
                }
                Design.MotionRegistration { running: travel.running }
                onCanAnimateChanged: if (!canAnimate && travel.running) travel.complete()
                // 宽度或字号改变后按当前行宽测量短摘要。测量项不进入选区或读屏树。
                TextEdit {
                    id: measure
                    width: parent.width; visible: false; readOnly: true; Accessible.ignored: true
                    textFormat: TextEdit.RichText; wrapMode: TextEdit.Wrap
                    font: quoteText.font
                    text: excerptBox.showingFull ? excerptBox.paragraph(excerptBox.preview) : ""
                }
                Design.SelectableText {
                    id: quoteText
                    width: parent.width
                    textFormat: TextEdit.RichText
                    text: excerptBox.paragraph(excerptBox.showingFull ? row.quote : excerptBox.preview)
                    font.pixelSize: Design.Theme.bodySize; color: Design.Theme.text
                    fixedViewport: true
                    selectionView: feed.selectionView
                }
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
                    Accessible.role: Accessible.Button
                    visible: row.inlineArtifact
                    highlighted: feed.delivery.selectedTask === row.modelData.id
                    Accessible.selected: highlighted
                    Accessible.description: row.files ? Design.UiText.format("交付文件 %1",[row.files]) : ""
                    ToolTip.visible: hovered && row.files > 0
                    ToolTip.text: Accessible.description
                    ToolTip.delay: 500
                    horizontalPadding: 0; verticalPadding: 4
                    implicitHeight: Design.Theme.dialogButtonHeight
                    width: Math.min(implicitWidth, actions.width)
                    // 标题来自任务原文，按纯文本显示，保留 & 等字符。
                    hoverEnabled: true
                    contentItem: RowLayout {
                        spacing: 5
                        Design.Icon {
                            name: "file"; color: Design.Theme.accent
                            implicitWidth: 14; implicitHeight: 14
                        }
                        Design.InterfaceLabel {
                            Layout.fillWidth: true; Layout.minimumWidth: 0
                            text: feed.delivery.taskLabel(row.modelData)
                            textFormat: Text.PlainText; elide: Text.ElideRight
                            font.pixelSize: Design.Theme.bodySize; color: Design.Theme.accent
                        }
                    }
                    background: Rectangle {
                        radius: Design.Theme.controlRadius
                        // 固定色相只调透明度，避免透明黑插值造成移入、移出时灰闪。
                        color: Design.Theme.selected
                        opacity: openArtifact.visualFocus || openArtifact.down ? 1 :
                            openArtifact.highlighted ? 0.85 : openArtifact.hovered ? 0.45 : 0
                        Behavior on opacity {
                            enabled: excerptBox.canAnimate
                            NumberAnimation { duration: Design.Theme.pressDuration; easing.type: Easing.OutQuad }
                        }
                        border.color: openArtifact.visualFocus ? Design.Theme.accent : "transparent"
                    }
                    Accessible.name: Design.UiText.get("查看成果") + " · " + row.modelData.title
                    onClicked: feed.delivery.inspect(row.modelData.id,true)
                }
                ItemDelegate {
                    id: expand
                    Accessible.role: Accessible.Button
                    visible: row.quote.length > 108
                    horizontalPadding: 0; verticalPadding: 4
                    implicitHeight: Design.Theme.dialogButtonHeight
                    hoverEnabled: true
                    Accessible.name: text
                    // 图标和文字共用一条颜色曲线，悬停不改变按钮宽度或位置。
                    property color ink: hovered || down || visualFocus ? Design.Theme.accent : Design.Theme.secondary
                    Behavior on ink {
                        enabled: excerptBox.canAnimate
                        ColorAnimation { duration: Design.Theme.pressDuration; easing.type: Easing.OutQuad }
                    }
                    Accessible.expandable: true
                    Accessible.expanded: row.expandedQuote
                    contentItem: RowLayout {
                        spacing: 4
                        Design.InterfaceLabel {
                            text: expand.text
                            font.pixelSize: Design.Theme.bodySize
                            color: expand.ink
                        }
                        Design.Icon {
                            name: "right"; implicitWidth: 12; implicitHeight: 12
                            color: expand.ink
                            rotation: 90 + 180 * excerptBox.progress
                        }
                    }
                    background: Rectangle {
                        radius: Design.Theme.controlRadius
                        color: "transparent"
                        border.color: expand.visualFocus ? Design.Theme.accent : "transparent"
                    }
                    text: Design.UiText.get(row.expandedQuote ? "收起摘要" : "展开摘要")
                    onClicked: {
                        if (!row.expandedQuote && !row.confirmQuote()) return
                        feed.readingStarted()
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
                // 选中只改变原入口的底色，不能把行内标题换成卡片，避免推移摘要与后续消息。
                // 运行时保持行内入口高度稳定，新增消息不能把正在阅读的封面替换成小链接。
                readonly property bool card: !feed.terminal && !feed.delivery.live &&
                    (feed.compact || row.modelData.id === feed.reports[feed.reports.length-1]?.id)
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
    // 当前执行来自宿主的实时摘要，不创建员工消息，也不把待核对标记为完成。
    RowLayout {
        id: liveRow
        Layout.fillWidth: true
        Layout.topMargin: feed.shortViewport ? 4 : 14
        // 宿主取证和节点交接期间可能没有运行中的员工。只说明流程状态，不预判验收结果。
        readonly property bool betweenSteps: feed.batch.state === 1 && !feed.delivery.gates.length &&
            !feed.delivery.focusTask && feed.delivery.rows.length > 0 &&
            feed.delivery.rows.every(t => t.state === 4)
        visible: feed.readable && !feed.compact && (betweenSteps ||
            (!!feed.delivery.focusTask && (feed.delivery.live || !feed.delivery.reportCount)))
        // 查看并行任务时跟随所选任务，历史报告的选择不替换运行中的状态。
        readonly property var task: feed.delivery.attention || feed.delivery.rows.find(t => t.id === feed.delivery.selectedTask &&
            [1,2,3].includes(t.state)) || feed.delivery.focusTask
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
                    const task = liveRow.task
                    if (liveRow.betweenSteps && !d.batch.waitingReason) return Design.UiText.get("流程进行中，等待下一步")
                    if (!task || d.batch.waitingReason) return d.summary
                    if (!d.unresolved) return [d.name(task), d.taskLabel(task), d.status(task)].filter(Boolean).join(" · ")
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
            visible: feed.width >= 480 && !!liveRow.task?.hasRun &&
                (!feed.delivery.unresolved || (feed.delivery.rows.length === 1 && feed.delivery.focusTask.state === 7))
            text: Design.UiText.get("查看会话")
            palette.windowText: Design.Theme.accent
            onClicked: if (liveRow.task) feed.delivery.inspect(liveRow.task.id, false)
        }
    }
    Design.DialogAction {
        // 终审报告不可读时，其他员工已授权的交付文件仍能逐项查看。
        visible: feed.readable && feed.terminal && !feed.reports.some(t => t.id === feed.batch.deliveryTask)
        text: Design.UiText.get("交付文件索引")
        quiet: true
        onClicked: feed.delivery.filesRequested()
    }
    // 终审报告不可读时，保留原有的人工参与路径。
    Decision {
        attachedToReport: !feed.reports.some(t => t.id === feed.batch.deliveryTask)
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
        visible: attachedToReport && feed.readable && feed.delivery.gates.length > 0 &&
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
        visible: feed.readable && !!feed.batch.autoDecision
        textFormat: Text.PlainText; wrapMode: Text.Wrap; font.pixelSize: Design.Theme.bodySize
        color: feed.batch.autoDecision === 4 ? Design.Theme.secondary : Design.Theme.warning
        text: feed.batch.autoDecision === 4 ? Design.UiText.get("只读验证通过，已自动验收") + " · " + (feed.batch.deliveryVersion || "").slice(0,8)
            : feed.batch.autoDecision === 5 ? Design.UiText.error(feed.batch.detail) : ""
    }
    // 仅展示本批次人工节点的真实通过事件。查看记录不重复提交决定。
    ColumnLayout {
        id: confirmations
        visible: feed.readable && feed.delivery.batch.approvedCount > 0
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
