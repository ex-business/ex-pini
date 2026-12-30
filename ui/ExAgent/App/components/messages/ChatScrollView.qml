pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQml.Models
import ExAgent.Chat
import ExAgent.App as Design

ListView {
    id: transcript
    // 边距由容器决定，切换通知或员工身份不应改变正文宽度。
    property int horizontalInset: 24
    // 需求团队回报跟随原消息一起滚动，普通会话不创建额外内容。
    property Component reportFeed: null
    property string speakerName: ""
    property string speakerPosition: ""
    required property QtObject controller
    property bool showAcceptanceContext: true
    signal participationPrepared(string session)
    // 主窗口的消息和侧栏共用同一份已授权快照。嵌入式会话仍可独立工作。
    property string monitoredParticipation: ""
    property int accessVersion: 0
    // 只订阅运行时变化，不为读取一个修订号反序列化整个任务目录。
    Connections {
        target: transcript.controller.teamRuntime
        function onChanged() { if (transcript.visible) ++transcript.accessVersion }
    }
    readonly property var participation: {
        // 资源预览保留原会话 ID，不能将原会话的验收信息带入预览。
        if (!visible || controller.previewMode) return {}
        const access = accessVersion
        return controller.teamRuntime?.participationContext(controller.currentSessionId) || ({})
    }
    Timer {
        interval: 2000
        repeat: true
        running: transcript.visible && !transcript.controller.previewMode && !!transcript.monitoredParticipation
            && transcript.monitoredParticipation === transcript.controller.currentSessionId
        onTriggered: {
            // 授权目录和执行账本独立变更。失权后清空摘要，授权恢复后仍能重新进入。
            const context = transcript.participation
            if (!context.id || context.multipleWorkspaces || !transcript.controller.teamRuntime.taskMessageAccessCurrent(context.directoryRevision))
                ++transcript.accessVersion
        }
    }
    signal deliveryRequested(string workflow)
    readonly property alias documentLinks: links
    Design.TaskMessageLinks {
        id: links
        controller: transcript.controller
        onReturned: message => {
            // 窄窗重排可能把卡片挤出视口。原位可见就不滚动，否则找回打开的那一行。
            if (!transcript.visible || transcript.jumpMessageId) return
            const row = transcript.selectionDocument.orderOf(message)
            if (row < 0) return
            transcript.forceLayout()
            const item = transcript.itemAtIndex(row) as MessageRow
            const card = item?.deliveryItem
            if (card) {
                const top = card.mapToItem(transcript, 0, 0).y
                if (top >= 0 && top + card.height <= transcript.height) return
            }
            transcript.followingEnd = false
            transcript.positionViewAtIndex(row, ListView.End)
        }
    }
    function refreshParticipationPresentation() {
        // 首次打开时若权限已失效，仍按会话 ID 复核恢复，不把未授权内容放入控件。
        if (!visible) return
        const session = controller.currentSessionId
        const runtime = controller.teamRuntime
        const linked = session && (typeof runtime?.hasSessionParticipation === "function"
            ? runtime.hasSessionParticipation(session)
            : (runtime?.data.participations || []).some(r => r.session === session))
        monitoredParticipation = linked ? session : ""
        controller.messages.setParticipationRequest(participation.id || "")
    }
    Design.ConversationReading { id: reading }
    Component.onCompleted: {
        reading.session = controller.previewMode ? "" : controller.currentSessionId
        refreshParticipationPresentation()
    }
    onParticipationChanged: if (controller && visible) Qt.callLater(refreshParticipationPresentation)
    onVisibleChanged: if (visible && controller) {
        Qt.callLater(refreshParticipationPresentation)
        if (jumpMessageId) Qt.callLater(positionPendingMessage)
        // 后台积累的布局变动只在返回时合并处理，正在阅读历史消息时不拉回底部。
        else if (followingEnd) latestLayout.start()
    }
    Connections {
        target: transcript.controller.messages
        function onModelAboutToBeReset() {
            transcript.sessionPositioned = false
            if (transcript.visible) reading.remember(transcript, transcript.topMessage())
        }
        function onRowsInserted() {
            if (transcript.visible && transcript.jumpMessageId && !transcript.alignmentPass)
                Qt.callLater(transcript.positionPendingMessage)
        }
        function onModelReset() {
            Qt.callLater(transcript.refreshParticipationPresentation)
            // 独立宿主先返回会话，再投递模型重置。新行就绪后直接定位，不等待下一次分页计时。
            if (transcript.visible && transcript.jumpMessageId)
                Qt.callLater(transcript.positionPendingMessage)
        }
    }
    signal fileRequested(string path)
    signal imageRequested(var image)
    readonly property alias selectionDocument: selectionLayer.document
    readonly property alias selectionManager: selectionLayer
    function stop() { transcriptWheel.stop() }
    property var layoutAnchor: null
    property bool sessionPositioned: false
    function resetForSession(locating = false) {
        // 标题更新和重复通知不代表换页。模型重置后即使 ID 相同也要重新恢复。
        if (sessionPositioned && !controller.previewMode && reading.session === controller.currentSessionId) return
        sessionPositioned = true
        // 后台派发也可能通知会话更新。同一会话尚在加载目标页时，不打断已授权的定位。
        if (jumpMessageId && !controller.previewMode && jumpSessionId === controller.currentSessionId) {
            // 分离宿主先返回跳转请求再发重置通知，阅读记录也必须归到新会话。
            reading.session = jumpSessionId
            if (visible && !alignmentPass) positionPendingMessage()
            return
        }
        renderPolicy.reset()
        layoutAnchor = null; pinnedMessage = ""; pinLayout.stop(); groupDisclosure.stop(); disclosureGroupId = ""
        waitingOlder = false
        cancelJump()
        stop()
        selectionLayer.finish()
        if (locating) {
            // 控制器已换页，后续由显式目标接管。此时不显示默认尾部或旧的阅读标记。
            latestLayout.stop()
            followingEnd = false
            reading.session = controller.currentSessionId
        } else if (!reading.resume(transcript)) revealLatest()
    }
    Design.ChatSelectionLayer {
        id: selectionLayer
        view: transcript
        model: transcript.controller.messages
        onOlderPageRequested: transcript.loadPreviousPage()
        onLayoutChangeStarting: transcript.captureLayoutAnchor()
        onLayoutChangeFinished: Qt.callLater(transcript.restoreLayoutAnchor)
    }
    function captureLayoutAnchor() {
        // 显式定位期间只保留目标消息，不再捕获重排经过的临时首行。
        if (jumpMessageId || followingEnd || layoutAnchor || loadingOlder || moving) return
        const message = topMessage()
        if (!message) return
        const block = message.readingBlock()
        layoutAnchor = {id: message.messageId, offset: contentY - message.y, scrollY: contentY,
                        duringScroll: renderPolicy.scrolling, block: block, blockId: block?.blockId,
                        index: block?.blockIndex, blockY: block ? block.mapToItem(transcript, 0, 0).y : 0}
    }
    function topMessage() {
        // 顶部可能落在消息间距或折叠行上；按实际相交的可见消息找锚点，不能因此放弃位置保持。
        let message = null
        for (const child of contentItem.children) {
            const row = child as MessageRow
            if (!row || row.pooled || !row.visible || row.height <= 0 || row.y + row.height <= contentY || row.y >= contentY + height) continue
            if (!message || row.y < message.y) message = row
        }
        return message
    }
    property string disclosureGroupId: ""
    function beginContentDisclosure() {
        // 展开内容只停止惯性，沿用用户当前的阅读模式。
        transcriptWheel.stop()
    }
    function beginGroupDisclosure(id: string) { beginContentDisclosure(); disclosureGroupId = id; groupDisclosure.restart() }
    Timer {
        id: groupDisclosure
        interval: 16
        onTriggered: {
            // 等待实际动画完成，再卸载内容与复核锚点，避免残留空白。
            for (const child of transcript.contentItem.children) {
                if (child instanceof MessageRow && child.disclosureAnimating) { restart(); return }
            }
            transcript.disclosureGroupId = ""
            transcript.settlePinnedMessage()
        }
    }
    property string pinnedMessage: ""
    property int pinPass: 0
    function holdInstructionHeader(id: string, viewportY: real, opening: bool) {
        // 取消上一条消息的延迟定位。仅在用户主动阅读时暂停跟随，收起回到底部再恢复。
        pinLayout.stop()
        pinnedMessage = ""
        followingEnd = false
        layoutAnchor = {id: id, offset: -viewportY}
        const pending = layoutAnchor
        Qt.callLater(function() {
            if (pending !== transcript.layoutAnchor) return
            transcript.restoreLayoutAnchor()
            if (!opening && transcript.atYEnd && !transcript.moving)
                transcript.followingEnd = Design.ChatPreferences.followMode === 1
        })
    }
    function pinMessageAnchor(id: string, viewportY: real) {
        if (followingEnd) return
        layoutAnchor = {id: id, offset: -viewportY}
        pinnedMessage = id
        pinPass = 0
    }
    function settlePinnedMessage() { if (!groupDisclosure.running) pinLayout.restart() }
    Timer {
        id: pinLayout
        interval: 16
        repeat: true
        onTriggered: {
            // ListView会分批修正回收行的高度；短暂复核，保证折叠后的标题仍可见。
            if (transcript.followingEnd) { stop(); return }
            const row = transcript.selectionDocument.orderOf(transcript.pinnedMessage)
            if (row < 0) { stop(); return }
            transcript.forceLayout()
            transcript.positionViewAtIndex(row, ListView.Contain)
            if (++transcript.pinPass >= 3) { stop(); transcript.pinnedMessage = "" }
        }
    }
    function restoreLayoutAnchor() {
        const anchor = layoutAnchor; layoutAnchor = null
        if (!anchor || followingEnd || loadingOlder || moving) return
        // 滚动中的发布只补偿同一输入位置的重排；新滚轮位移或列表自行调整后不回拉。
        if ((anchor.duringScroll || renderPolicy.scrolling) && anchor.scrollY !== contentY) return
        renderPolicy.adjustingLayout = true
        try {
            forceLayout()
            const row = selectionDocument.orderOf(anchor.id)
            if (row >= 0 && !itemAtIndex(row) && !anchor.duringScroll && !renderPolicy.scrolling) positionViewAtIndex(row, ListView.Beginning)
            const item = row >= 0 ? itemAtIndex(row) : null
            if (item) {
                const before = contentY
                // 保持可见块相对视口的位置；槽位被复用、销毁或关闭时退回原消息锚点。
                const block = anchor.block
                const validBlock = block && !block.pooled && block.visible && block.height > 0 &&
                        block.messageId === anchor.id && block.blockId === anchor.blockId && block.blockIndex === anchor.index
                const target = validBlock ? before + block.mapToItem(transcript, 0, 0).y - anchor.blockY : item.y + anchor.offset
                contentY = Math.max(originY - topMargin, Math.min(Math.max(originY - topMargin, originY + contentHeight - height + bottomMargin), target))
                Design.PerformanceTrace.layoutAnchor(contentY - before, contentY - target, Boolean(validBlock))
            }
        } finally { renderPolicy.adjustingLayout = false }
    }
    // GUI 动画阶段的快照与随后的提交帧关联；工具行计入可见行，不充当正文块。
    function viewportCoverage(): vector4d {
        let rows = 0, expected = 0, loaded = 0, ready = 0
        for (const child of contentItem.children) {
            const row = child as MessageRow
            if (!row || row.pooled || !row.visible || row.height <= 0 || row.y >= contentY + height || row.y + row.height <= contentY) continue
            ++rows
            const content = row.messageBody()
            if (!content) continue
            const blocks = content.proseCoverage(transcript)
            expected += blocks.x; loaded += blocks.y; ready += blocks.z
        }
        return Qt.vector4d(rows, expected, loaded, ready)
    }
    objectName: "messageList"
    property bool pixelWheelEnabled: true
    property bool pixelWheelAnimated: Design.Theme.motionEnabled
    readonly property bool pixelWheelMoving: transcriptWheel.kineticRunning
    function pixelScrollBy(x: real, y: real): point { return Qt.point(0, transcriptWheel.consumePixels(y)) }
    signal pixelScrollStarted()
    readonly property int prefetchDirection: renderPolicy.direction
    readonly property real prefetchSpeed: renderPolicy.speed
    readonly property int prefetchAhead: renderPolicy.aheadPixels
    readonly property int prefetchBehind: renderPolicy.behindPixels
    readonly property alias fastScrolling: renderPolicy.fast
    readonly property alias renderPolicy: renderPolicy
    Design.ScrollRenderPolicy { id: renderPolicy; view: transcript }
    anchors.fill: parent
    visible: transcript.controller.messages.count > 0
    clip: true
    pixelAligned: true
    reuseItems: true
    // 跳转期间先排版可见行，屏幕外的委托由 ListView 分帧预建。总缓冲范围不变。
    readonly property int immediateMargin: jumpMessageId ? 0 : renderPolicy.layoutMargin
    displayMarginBeginning: immediateMargin
    displayMarginEnd: immediateMargin
    // 锚点未落定时避免异步创建旧位置的行。落定后恢复完整缓存。
    // 输入框出现图片时视口会重排，预载距离和布局边距可能在不同帧更新。
    cacheBuffer: jumpMessageId && !alignmentPass ? 0 : Math.max(0, renderPolicy.preloadPixels - immediateMargin)
    // ListView 对零高度项仍会累加间隔。只给实际可见行留白，收起长组不留空洞。
    spacing: 0
    topMargin: 24
    bottomMargin: 15
    boundsBehavior: Flickable.DragAndOvershootBounds
    acceptedButtons: Qt.NoButton
    model: transcript.controller.messages
    property bool followingEnd: Design.ChatPreferences.followMode === 1
    // 仅在形成选区时暂停跟随，避免新消息拉走阅读位置，也允许用户主动回到底部。
    readonly property bool hasReadingSelection: selectionLayer.document.selectionLength > 0
    onHasReadingSelectionChanged: if (hasReadingSelection) followingEnd = false
    Connections { target: Design.ChatPreferences; function onDisplayChangeStarting() { transcript.captureLayoutAnchor() } function onFollowModeChanged() { transcript.followingEnd = Design.ChatPreferences.followMode === 1 && transcript.atYEnd } }
    property bool loadingOlder: false
    property bool waitingOlder: false
    Design.HistoryPagePreloader {
        view: transcript
        messages: transcript.controller.messages
        policy: renderPolicy
        followingEnd: transcript.followingEnd
        suspended: transcript.loadingOlder || transcript.jumpTarget >= 0
                   || transcriptScrollBar.pressed || Boolean(selectionLayer.origin)
    }
    Connections {
        target: transcript.controller.messages
        function onPageFailure(error: string) { transcript.waitingOlder = false; transcript.cancelJump() }
        function onOlderPageReady() {
            if (transcript.jumpTarget >= 0) jumpPage.restart()
            else if (transcript.waitingOlder) {
                transcript.waitingOlder = false
                if (transcript.contentY - transcript.originY < 120) transcript.loadPreviousPage()
            }
        }
    }
    property int jumpTarget: -1
    property string jumpMessageId: ""
    property string jumpSessionId: ""
    property var jumpOffset: null
    property int alignmentPass: 0
    property string jumpTaskId: ""
    // 目标上方的指令行会在布局阶段折叠。同帧跟随目标行，避免下一次定时复核才跳回。
    property Item landingRow: null
    Connections {
        target: transcript.landingRow
        function onYChanged() {
            const row = transcript.landingRow
            if (!row || row.pooled || row.messageId !== transcript.jumpMessageId ||
                    transcript.moving || !transcript.visible || transcript.followingEnd) return
            const minY = transcript.originY - transcript.topMargin
            const maxY = transcript.originY + transcript.contentHeight - transcript.height + transcript.bottomMargin
            transcript.contentY = Math.max(minY, Math.min(maxY, row.y))
        }
    }
    function cancelJump() {
        landingRow = null
        jumpPage.stop()
        alignmentPass = 0
        jumpOffset = null
        jumpTarget = -1
        jumpSessionId = ""
        jumpTaskId = ""
        jumpMessageId = ""
    }
    function seekMessage(anchor, task = "") {
        links.userScrolled()
        if (controller.previewMode || !anchor.message || anchor.session !== controller.currentSessionId || anchor.position < 0) return
        // 保留原有分页读取节奏，显式定位时取消贴底和旧布局补偿。
        transcriptWheel.stop()
        layoutAnchor = null
        pinnedMessage = ""
        pinLayout.stop()
        waitingOlder = false
        cancelFlick()
        followingEnd = false
        jumpPage.stop()
        latestLayout.stop()
        landingRow = null
        jumpSessionId = anchor.session
        jumpMessageId = anchor.message
        alignmentPass = 0
        jumpOffset = anchor.offset ?? null
        jumpTaskId = task
        jumpTarget = anchor.position
        // 任务首条指令可能在默认窗口之前。先补一页，避免首帧显示不相关的末尾消息。
        const history = controller.messages
        if (task && jumpOffset === null && jumpTarget < history.totalCount - history.count &&
                history.hasOlder && !history.olderLoading)
            history.loadOlder()
        // 合并同一轮的恢复与显式任务定位，等侧栏宽度和回复索引更新后再计算落点。
        if (jumpOffset === null && visible && width > 0 && height > 0)
            positionPendingMessage()
        else Qt.callLater(transcript.positionPendingMessage)
    }
    function positionPendingMessage() {
        if (!visible || !jumpMessageId || alignmentPass || jumpSessionId !== controller.currentSessionId || controller.previewMode) return
        // 折叠投影下，历史序号不等于当前行号。已加载的消息以实际 ID 为准，缺失时才请求分页。
        const row = selectionDocument.orderOf(jumpMessageId)
        if (row >= 0 && height > 0 && width > 0) {
            jumpPage.stop()
            forceLayout()
            positionLoadedTarget(row)
            return
        }
        jumpPage.restart()
    }
    function positionLoadedTarget(row: int) {
        if (jumpMessageId && jumpOffset !== null) {
            if (!alignmentPass) controller.messages.revealActivity(row)
            restoreReadingOffset()
            return
        }
        // 显式打开任务优先展示已授权的交付回复，否则定位原始指令。
        const delivery = jumpTaskId ? links.messageForTask(jumpTaskId) : ""
        const reply = delivery ? selectionDocument.orderOf(delivery) : -1
        const target = reply >= 0 ? reply : row
        if (jumpMessageId) controller.messages.revealActivity(target)
        forceLayout()
        positionViewAtIndex(target, ListView.Beginning)
        // 显式任务定位后锁定实际回复，不重复查询任务索引。复用行高度更新时保持同一阅读起点。
        const item = itemAtIndex(target)
        if (jumpMessageId && item && !item.pooled && item.messageId && item.height > 0) {
            landingRow = item
            jumpMessageId = item.messageId
            jumpTaskId = ""
            jumpOffset = 0
            alignmentPass = 1
            restoreReadingOffset()
        } else cancelJump()
    }
    function restoreReadingOffset() {
        layoutAnchor = { id: jumpMessageId, offset: jumpOffset, scrollY: contentY }
        restoreLayoutAnchor()
        // 异步富文本可能继续修正上方行高；复核中收到用户滚动时由原有取消路径接管。
        if (++alignmentPass <= 6) jumpPage.restart()
        else cancelJump()
    }
    function seekFraction(fraction: real) {
        links.userScrolled()
        cancelJump()
        transcriptWheel.stop()
        followingEnd = false
        jumpTarget = Math.round(fraction * Math.max(0, transcript.controller.messages.totalCount - 1))
        jumpPage.restart()
    }
    Timer {
        id: jumpPage
        interval: 16
        onTriggered: {
            if (transcript.jumpMessageId && (transcript.controller.previewMode || transcript.jumpSessionId !== transcript.controller.currentSessionId)) {
                transcript.cancelJump()
                return
            }
            // 已落到真实回复时只校正视口。反复分页查询和强制布局会让列表回到估算位置。
            const item = transcript.landingRow
            if (transcript.alignmentPass && item && !item.pooled && item.height > 0 &&
                    item.messageId === transcript.jumpMessageId && transcript.visible && !transcript.moving) {
                const minY = transcript.originY - transcript.topMargin
                const maxY = transcript.originY + transcript.contentHeight - transcript.height + transcript.bottomMargin
                const y = Math.max(minY, Math.min(maxY, item.y))
                if (Math.abs(transcript.contentY - y) >= 1) transcript.contentY = y
                if (++transcript.alignmentPass <= 6) restart()
                else transcript.cancelJump()
                return
            }
            const first = transcript.controller.messages.totalCount - transcript.controller.messages.count
            if (transcript.jumpTarget < first && transcript.controller.messages.hasOlder) {
                if (transcript.controller.messages.loadOlder() > 0) { restart(); return }
                if (transcript.controller.messages.olderLoading) return
            }
            transcript.forceLayout()
            // 位置只用于加载历史，落点必须再次匹配消息 ID，防止误跳同会话的其他回合。
            const row = transcript.jumpMessageId ? transcript.selectionDocument.orderOf(transcript.jumpMessageId)
                : Math.max(0, transcript.jumpTarget - (transcript.controller.messages.totalCount - transcript.controller.messages.count))
            if (row >= 0) transcript.positionLoadedTarget(row)
            else transcript.cancelJump()
        }
    }
    Design.SmoothWheel {
        id: transcriptWheel
        // 聊天正文减缓滚轮脉冲的速度峰值；长帧最多推进约 33 毫秒，余量在后续帧完成。
        paceFrames: true
        responseRate: 32
        settlingRate: 50
        maxFrameStep: 1 / 30
        maxSpeed: Math.max(1, transcript.height) * 8
        view: transcript
        selectionManager: selectionLayer
        onScrollingStarted: { links.userScrolled(); if (transcript.jumpMessageId) transcript.cancelJump(); renderPolicy.beginScroll(); transcript.layoutAnchor = null; transcript.pinnedMessage = ""; pinLayout.stop(); groupDisclosure.stop(); transcript.disclosureGroupId = ""; transcript.followingEnd = false }
        onScrollingSettled: {
            if (transcriptScrollBar.pressed || selectionLayer.origin) return
            if (!transcript.jumpMessageId && transcript.atYEnd) transcript.followingEnd = Design.ChatPreferences.followMode === 1
            if (transcript.contentY - transcript.originY < 120) transcript.loadPreviousPage()
        }
    }
    function loadPreviousPage(retry = false) {
        if (loadingOlder || jumpTarget >= 0 || transcriptScrollBar.pressed || transcriptWheel.animating || !transcript.controller.messages.hasOlder) return
        if (!transcript.controller.messages.olderReady) {
            waitingOlder = true
            // 仅用户明确点击时清除读取失败标记，自动滚动不循环重试损坏资源。
            if (retry) transcript.controller.messages.loadOlder()
            else transcript.controller.messages.prefetchOlder()
            return
        }
        loadingOlder = true
        followingEnd = false
        const row = Math.max(0, indexAt(width / 2, contentY + 2))
        const item = itemAtIndex(row)
        const inset = item ? contentY - item.y : 0
        const added = transcript.controller.messages.loadOlder()
        forceLayout()
        positionViewAtIndex(row + added, ListView.Beginning)
        const retained = itemAtIndex(row + added)
        if (retained) contentY = retained.y + inset
        Qt.callLater(() => { transcript.loadingOlder = false })
    }
    // 交付是后续讨论的背景。历史放在最早一页前面，避免贴尾滚动时遮住新回复。
    header: Item {
        width: transcript.width
        height: transcript.controller.messages.hasOlder ? 48
                : reports.height + (participationBody.visible ? participationBody.implicitHeight + 16 : 0)
        Loader {
            id: reports
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.max(0, Math.min(parent.width - 12, Design.ChatPreferences.textWidth))
            active: transcript.visible && transcript.count > 0 && !!transcript.reportFeed
                    && !transcript.controller.messages.hasOlder
            sourceComponent: transcript.reportFeed
            Connections {
                target: reports.item as Design.DeliveryReportFeed
                function onPositionRequested(target) {
                    const feed = reports.item as Design.DeliveryReportFeed
                    if (!feed || !transcript.visible) return
                    // 用户主动定位历史成果时停止自动贴尾，下一次主动回到底部可恢复跟随。
                    if (transcript.jumpMessageId) transcript.cancelJump()
                    transcript.followingEnd = false
                    transcript.forceLayout()
                    feed.positionIn(transcript,target)
                }
            }
            height: active && item ? (item as Item).implicitHeight + 20 : 0
        }
        ColumnLayout {
            id: participationBody
            y: reports.height
            readonly property var context: transcript.participation
            readonly property bool acceptanceMessage: !transcript.showAcceptanceContext && context.kind === 2
            visible: !transcript.controller.messages.hasOlder && !!context.id
            width: Math.max(0,Math.min(parent.width-48,Design.ChatPreferences.textWidth))
            anchors.horizontalCenter: parent.horizontalCenter
            spacing:12
            Loader {
                Layout.fillWidth: true
                active: participationBody.visible && participationBody.acceptanceMessage
                visible: active
                sourceComponent: Design.AcceptanceMessage {
                    request: participationBody.context
                    controller: transcript.controller
                    onDeliveryRequested: workflow => transcript.deliveryRequested(workflow)
                    onReadingRequested: files => links.showAcceptance(participationBody.context, files)
                }
            }
            Design.AcceptanceConversationContext {
                Layout.fillWidth:true
                visible:transcript.showAcceptanceContext && participationBody.context.kind===2
                controller:transcript.controller
                request:participationBody.context
                onReportRequested: links.showAcceptance(participationBody.context, false)
            }
            Design.HumanParticipationCard {
                Layout.fillWidth:true
                acceptanceSummary: participationBody.acceptanceMessage
                runtime:transcript.controller.teamRuntime
                request:participationBody.context
                sessionId:transcript.controller.currentSessionId
                actionable: {
                    const revision = transcript.accessVersion
                    return [0,5].includes(request.state) && !transcript.controller.teamRuntime.participationTag(sessionId).request
                }
                onParticipateRequested: {
                    if (runtime.resumeParticipationTag(sessionId, request.id)) transcript.participationPrepared(sessionId)
                }
                onReplyPrepared: transcript.participationPrepared(sessionId)
            }
        }
        Button {
            id: olderMessagesButton
            anchors.centerIn: parent
            visible: transcript.controller.messages.hasOlder
            text: "加载更早的消息 · 还有 " + (transcript.controller.messages.totalCount - transcript.controller.messages.count) + " 条"
            flat: true
            onClicked: transcript.loadPreviousPage(true)
            contentItem: Text { text: olderMessagesButton.text; color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize }
            background: Rectangle { radius: Design.Theme.controlRadius; color: olderMessagesButton.hovered ? Design.Theme.hover : "transparent" }
        }
    }
    onDraggingChanged: if (dragging) {
        links.userScrolled()
        if (jumpMessageId) cancelJump()
        followingEnd = false
    }
    onMovementEnded: {
        if (!jumpMessageId && !selectionLayer.origin && !transcriptScrollBar.pressed && atYEnd) followingEnd = Design.ChatPreferences.followMode === 1
        if (!transcriptScrollBar.pressed && !transcriptWheel.animating && contentY - originY < 120 && transcript.controller.messages.hasOlder) loadPreviousPage()
    }
    ScrollBar.vertical: ScrollBar {
        id: transcriptScrollBar
        width: 6
        policy: ScrollBar.AsNeeded
        // cancelFlick 会同步触发 movementEnded，必须最后再关闭自动贴底。
        onPressedChanged: {
            if (pressed) { links.userScrolled(); if (transcript.jumpMessageId) transcript.cancelJump(); transcriptWheel.stop(); transcript.followingEnd = false }
            else if (transcript.atYEnd) transcript.revealLatest()
        }
    }
    function revealLatest() {
        links.userScrolled()
        if (jumpMessageId) cancelJump()
        forceLayout(); positionViewAtEnd()
        followingEnd = Design.ChatPreferences.followMode === 1
        latestLayout.start()
    }
    // 合并同一页的数量与高度变化，执行时复核贴底状态，避免新滚动被旧定位拉回。
    onHeightChanged: if (visible && followingEnd) latestLayout.start()
    onCountChanged: if (visible && followingEnd) latestLayout.start()
    onContentHeightChanged: {
        // 富文本完成布局后再贴齐底部，避免误显示“回到最新消息”。
        if (visible && followingEnd) latestLayout.start()
    }
    Timer {
        id: latestLayout
        interval: 0
        onTriggered: {
            if (!transcript.visible || !transcript.followingEnd || transcript.jumpMessageId) return
            transcript.forceLayout()
            // 短验收会话的汇总在列表头，全部可见时从头排；只贴尾可能裁掉员工头像。
            if (transcript.participation.kind === 2 && !transcript.controller.messages.hasOlder && transcript.headerItem) {
                const last = transcript.count ? transcript.itemAtIndex(transcript.count - 1) : null
                const header = transcript.headerItem
                const extent = last ? last.y + last.height - header.y : header.height
                if ((!transcript.count || last) && extent + transcript.topMargin + transcript.bottomMargin <= transcript.height) {
                    transcript.positionViewAtBeginning()
                    return
                }
            }
            transcript.positionViewAtEnd()
        }
    }
    // 不同消息类型分别复用，避免工具记录把已创建的长回复控件反复替换掉。
    delegate: DelegateChooser {
        role: "messageKind"
        DelegateChoice { roleValue: 1; delegate: MessageRow {} }
        DelegateChoice { roleValue: 2; delegate: MessageRow {} }
        DelegateChoice { roleValue: 3; delegate: MessageRow {} }
        DelegateChoice { roleValue: 4; delegate: MessageRow {} }
    }
    component MessageRow: Item {
        id: messageRow
        required property int index
        required property string messageId
        required property int messageKind
        required property string content
        required property string messageTitle
        required property int messageStatus
        required property bool expanded
        required property var contentBlocks
        required property var changedFiles
        required property var activity
        required property var activityGroup
        required property var attachments
        width: ListView.view.width
        height: messageView.implicitHeight > 0 ? messageView.implicitHeight + 5 : 0
        property bool pooled: false
        Component.onCompleted: Design.PerformanceTrace.contentPhase(messageRow, 5, 0)
        ListView.onPooled: { pooled = true; Design.PerformanceTrace.contentPhase(messageRow, 5, 1) }
        ListView.onReused: { pooled = false; Design.PerformanceTrace.contentPhase(messageRow, 5, 2) }
        readonly property alias deliveryItem: messageView.deliveryItem
        function messageBody(): Design.MessageContent { return messageView.messageContent() }
        function readingBlock(): Item { return messageView.readingBlock(transcript) }
        readonly property bool disclosureAnimating: messageView.disclosureAnimating
        Design.MessageDelegate {
            id: messageView
            pooled: messageRow.pooled
            delivery: links.index[messageRow.messageId] || ({})
            dispatchDetails: dispatched ? links.index[messageRow.activity.dispatchRun] || ({}) : ({})
            onInstructionRequested: links.toggleInstruction(rowIndex, messageId, activity.dispatchRun)
            speakerName: delivery.employee || transcript.speakerName || "Pini Agent"
            speakerPosition: delivery.stage === "development" ? Design.UiText.get("开发")
                           : delivery.stage === "validation" ? Design.UiText.get("测试")
                           : delivery.position || transcript.speakerPosition
            onDeliverableRequested: entry => links.show(entry)
            // 未指定员工的项目会话仍使用统一身份行，并保留原有聊天边距。
            width: Math.max(0, Math.min(messageRow.width - 2 * transcript.horizontalInset, Design.ChatPreferences.textWidth))
            anchors.horizontalCenter: parent.horizontalCenter
            controller: transcript.controller
            outerWheel: transcriptWheel
            messageId: messageRow.messageId
            rowIndex: messageRow.index
            messageKind: messageRow.messageKind
            content: messageRow.content
            messageTitle: messageRow.messageTitle
            messageStatus: messageRow.messageStatus
            expanded: messageRow.expanded
            contentBlocks: messageRow.contentBlocks
            changedFiles: messageRow.changedFiles
            activityGroup: messageRow.activityGroup
            activity: messageRow.activity
            attachments: messageRow.attachments
            onFileRequested: (path) => transcript.fileRequested(path)
            onImageRequested: (image) => transcript.imageRequested(image)
        }
    }
}
