pragma ComponentBehavior: Bound
import QtQuick
import "ProjectTaskPresentation.js" as Tasks
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
import "RequirementConversationPresentation.js" as Presentation

Control {
    id: root
    signal glassSettingsRequested()
    signal glassPluginsRequested()
    signal glassCreateRequested()
    // 工作台、协作和专注只改变视图。会话、阅读器、确认弹窗和交付观察器一直只有一份。
    property bool overview: false
    property bool editingTiles: false
    property bool focusedReading: false
    readonly property int layoutMode: overview ? 0 : focusedReading ? 2 : 1
    readonly property real gutter: Math.max(10, Math.min(42, width * .031))
    function switchLayout(mode, threadOnly = false) {
        overview = mode === 0
        if (!overview) editingTiles = false
        if (mode === 2) {
            focusedReading = true
            // 紧凑抽屉和宽窗侧栏有独立的显示记忆。专注时一并收起。
            conversationLayout.expanded = false
            conversationLayout.narrowOpen = false
            progressMode = false
        } else if (mode === 1) {
            focusedReading = false
            // 快捷操作返回协作会话，保留进度抽屉的折叠状态。
            if (threadOnly) showThreadHome(false)
            else if (delivery.batch.id && !delivery.expanded && !readingArea.expanded) showThreadHome(true)
            else if (showRelated && !conversationLayout.contextVisible) toggleRelated(false)
        }
        const item = overview ? grid : conversationLayout
        if (Design.Theme.motionEnabled && Design.InteractionMotion.allowed && visible) {
            pageFade.stop()
            pageFade.target = item
            pageFade.restart()
        }
    }
    NumberAnimation {
        id: pageFade
        property: "opacity"
        from: .72; to: 1; duration: 175
        easing.type: Easing.OutCubic
        onStopped: {
            const page = target as Item
            if (page) page.opacity = 1
        }
    }
    Design.MotionRegistration { running: pageFade.running }
    Connections {
        target: Design.InteractionMotion
        function onInterrupted() { if (pageFade.running) pageFade.complete() }
    }
    function canReplaceReader() {
        // 切换工作台保留原阅读器。打开另一个内容前让未提交的批注留在原任务上。
        const reader = resultLoader.item as Design.TaskDeliverableReader
        if (!reader || reader.canLeaveForProgress()) return true
        overview = false
        editingTiles = false
        hideProgress()
        return false
    }
    function openCard(key, task) {
        if (!pageActive || projectId !== delivery.controller.currentProjectId) return
        if (key !== 10 && !canReplaceReader()) return
        // 主会话只提供定位入口，不从其他需求拼接进度或审批权限。
        if (key === 13) {
            if (requirementId || !projectRequirements.length || controller.previewMode) return
            if (projectRequirements.length === 1) {
                const id = projectRequirements[0].id
                if (id) requirementRequested(id)
            } else {
                switchLayout(1)
                if (!conversationLayout.contextVisible || assignmentsVisible) toggleRelated(false)
            }
            return
        }
        if (key === 8) { glassPluginsRequested(); return }
        if (key === 9) { glassCreateRequested(); return }
        if (key === 10) { switchLayout(2); return }
        overview = false
        editingTiles = false
        if (key === 7) {
            if (record.id) delivery.goalRequested()
            else backRequested()
            return
        }
        if (key === 12 || (key === 0 && !delivery.batch.id)) {
            switchLayout(1, true)
            if (conversationLayout.compact) conversationLayout.closeContext()
            return
        }
        if (!delivery.batch.id) {
            if (key === 2) teamRequested()
            else if (key === 3) routing.begin(0)
            else if (key === 4) resultsRequested()
            else switchLayout(1)
            return
        }
        if (task && !delivery.rows.some(t => t.id === task)) return
        switch (key) {
        case 1: case 5:
            delivery.expanded = true
            delivery.usageVisible = key === 5
            break
        case 3: delivery.flowRequested(delivery.batch.id); break
        case 4:
            if (task) delivery.inspect(task,true)
            else if (heading.indexReady) heading.indexRequested()
            break
        case 11:
            if (heading.indexReady) delivery.filesRequested()
            break
        case 6: delivery.handleAttention(); break
        default:
            showThreadHome(false)
            switchLayout(1)
            if (task) delivery.selectTask(task)
        }
    }
    property bool notificationsOpen: false
    property bool followThread: false
    readonly property var classicFlow: {
        // 非流程图需求沿用已有修订与阶段关系，不能按员工名猜测原会话。
        if (!(pageActive || followThread) || !record.id || delivery.batch.id || controller.previewMode) return {}
        const row = (runtime.data.requirementFlows || []).find(f =>
            f.requirement === record.id && f.revision === version.revision)
        return row ? runtime.requirementConversationDetails(row.id) : {}
    }
    readonly property var classicThreads: {
        if (!(pageActive || followThread) || !record.id || delivery.batch.id || controller.previewMode) return []
        const data = runtime.data
        if (!classicFlow.id && !(data.projectTasks || []).some(t => t.project === projectId &&
                t.requirement === requirementId && t.requirementVersion === version.revision)) return []
        const names = new Map()
        for (const member of runtime.employeeOverview(projectId, "")) names.set(member.id,member.name)
        return Presentation.rows(data, projectId, requirementId, version.revision, classicFlow, [],
            names, "", true, key => Design.UiText.get(key), true).filter(t => t.linked && t.person)
    }
    readonly property string threadScope: delivery.batch.id || (classicThreads.length ? delivery.identity : "")
    readonly property string projectTitle: controller.projects.rows.find(r =>
        r.kind === ProjectNavigator.ProjectRow && r.project === projectId)?.title || ""
    // 仅首次进入可停靠的批次显示协作栏。主动收起后，轮询、通知和缩放均不应抢回面板。
    property string seenBatch: ""
    function offerCooperation() {
        if (overview || focusedReading || !pageActive || !visible || !showRelated || conversationLayout.compact ||
            !delivery.batch.id || seenBatch === delivery.batch.id) return
        seenBatch = delivery.batch.id
        if (!conversationLayout.contextVisible) showThreadHome(true)
    }
    onShowRelatedChanged: if (showRelated) Qt.callLater(offerCooperation)
    property bool progressMode: false
    property var progressBookmark: null
    readonly property bool progressOpen: progressMode && conversationLayout.contextVisible
    function hideProgress() {
        if (progressMode) conversationLayout.closeContext()
        progressMode = false
    }
    function showThreadHome(progress) {
        overview = false
        if (progress) focusedReading = false
        // 左侧待处理、顶栏和进度条共用同一入口，查看协作时不能卸载文档或清空批注。
        if (!progress) {
            if (!canReplaceReader()) return
            employeeDocument = null
            delivery.expanded = false
            readingDocument = false
            hideProgress()
            return
        }
        if (!delivery.batch.id) { hideProgress(); return }
        delivery.expanded = false
        readingArea.expanded = false
        assignmentsVisible = false
        seenBatch = delivery.batch.id
        progressMode = true
        if (!conversationLayout.contextVisible) conversationLayout.toggle()
    }
    function toggleProgress() {
        if (progressOpen) hideProgress()
        else showThreadHome(true)
    }
    required property var openParticipation
    required property QtObject controller
    Design.ProjectRoutingDialog {
        id:routing
        onExecutionStarted: { delivery.refresh(); delivery.expanded = false }
        runtime:root.runtime
        projectId:root.projectId
        requirementId:root.requirementId
        appendSuggestion: root.hasConversation && conversation.inputReady && conversation.setup
            ? text=>conversation.appendDraftReference(text) : null
    }
    // 首次发出需求后若马上切回工作台，原面板的定时复核会暂停。
    // 此处只更新缺失的会话归属，不主动打开会话、改变任职或触发发送。
    function syncPlannerContext() {
        if (!overview || !pageActive || !visible || !hasConversation || delivery.batch.id ||
                !conversation.setup || conversation.setupContext?.session) return
        const owner = conversation.identityKey
        const session = conversation.sessionId
        const binding = conversation.bindingId
        const rows = conversation.loadContexts()
        if (owner === conversation.identityKey && overview && pageActive && visible && hasConversation &&
            conversation.sessionId === session && binding === conversation.bindingId &&
            rows?.some(r => r.setup === 1 && r.project === projectId && r.session === session &&
                         r.binding === binding && r.ready === 1)) conversation.contexts = rows
    }
    onOverviewChanged: if (overview) {
        Qt.callLater(syncPlannerContext)
        if (intakeStatus.phase === Design.GlassPlanning.Unavailable) Qt.callLater(intakeStatus.refresh)
    }
    Design.GlassPlanning {
        id: intakeStatus
        agent: conversation.planner.agent
        // 不将员工会话、其他项目或已开始的批次投影成需求助手的运行状态。
        session: root.pageActive && root.visible && root.hasConversation && !conversation.planner.previewMode &&
                 root.projectId === conversation.planner.currentProjectId && !delivery.batch.id && !root.classicFlow.id &&
                 conversation.setup && conversation.inputReady && conversation.setupContext?.project === root.projectId &&
                 conversation.setupContext.session === conversation.sessionId ? conversation.sessionId : ""
    }
    signal intakeCatalogChanged()
    Component {
        id: intakeGuide
        RowLayout {
            id: guide
            property var catalog: ({})
            readonly property var config: catalog.binding || ({})
            readonly property var route: (config.routes || []).find(r => r.intent === 0)
            readonly property var team: (catalog.choices || []).find(t => t.id === config.team)
            readonly property var flow: (catalog.templates || []).find(t => t.id === route?.id)
            readonly property bool bound: !!team && !!flow
            readonly property bool needTeam: !catalog.error && !catalog.choices?.length
            readonly property bool needFlow: !catalog.error && !catalog.templates?.length
            readonly property bool missingAccess: !needTeam && !catalog.error &&
                (team ? !(catalog.authorizedTeams || []).includes(team.id) : !catalog.authorizedTeams?.length)
            property string preflight: ""
            readonly property bool canArrange: !preflight && !!root.requirementId && !catalog.error && !config.team && !catalog.authorizedTeams?.length
            readonly property string session: conversation.sessionId
            readonly property string project: root.projectId
            spacing: 4
            // 切换项目和绑定变更时重新读目录，不在每个流式片段或运行心跳时查库。
            function refresh() {
                catalog = project && root.hasConversation && conversation.setup ? root.runtime.projectRouting(project) : ({})
                preflight = project && root.requirementId && !catalog.error && !config.team &&
                    !catalog.authorizedTeams?.length && typeof root.runtime.deliveryPreflight === "function"
                    ? root.runtime.deliveryPreflight(project,root.requirementId) : ""
            }
            Component.onCompleted: refresh()
            onProjectChanged: Qt.callLater(refresh)
            onSessionChanged: Qt.callLater(refresh)
            Connections {
                target: root
                function onVersionChanged() { Qt.callLater(guide.refresh) }
                function onIntakeCatalogChanged() { Qt.callLater(guide.refresh) }
            }
            Connections {
                target: root.runtime
                function onProjectRoutesChanged() { Qt.callLater(guide.refresh) }
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: guide.width > 360 || !!guide.preflight || intakeStatus.attention || intakeStatus.busy
                font.pixelSize: Design.Theme.captionSize
                color: Design.Theme.secondary
                textFormat: Text.PlainText
                elide: Text.ElideRight
                text: guide.preflight || (intakeStatus.attention || intakeStatus.busy ? intakeStatus.detail : "") || (guide.catalog.error ? Design.UiText.get("项目配置暂不可用")
                    : guide.bound ? guide.team.name + "  /  " + guide.flow.name + " · v" + guide.route.version
                    : Design.UiText.get(guide.canArrange ? "AI 规划团队和流程，确认后启动" : guide.needTeam ? "可先整理需求，再配置团队" : guide.needFlow ? "流程库暂无模板" : guide.missingAccess ? "待配置团队任职"
                        : guide.team ? "待选择默认流程" : "待选择团队与流程"))
            }
            Item { visible: guide.width <= 360 && !guide.preflight && !intakeStatus.attention && !intakeStatus.busy; Layout.fillWidth: true }
            Design.DialogAction {
                visible: !intakeStatus.busy
                quiet: true
                text: Design.UiText.get(guide.needTeam ? "配置团队" : guide.needFlow ? "打开流程库"
                        : guide.bound ? "查看绑定" : "手动选择")
                onClicked: {
                    if (guide.needTeam) root.teamRequested()
                    else if (guide.needFlow) root.templatesRequested()
                    else routing.begin(0)
                }
            }
            Design.DialogAction {
                visible: !intakeStatus.busy && guide.missingAccess && !guide.needFlow && !guide.canArrange
                quiet: true
                text: Design.UiText.get("配置任职")
                onClicked: root.teamRequested()
            }
            Design.DialogAction {
                visible: !intakeStatus.busy && guide.canArrange
                primary: true
                enabled: conversation.canAskPlanner
                text: Design.UiText.get("AI 编排并交付")
                onClicked: conversation.askPlanner(guide.session,
                    "沿用本会话已保存的原需求和全部验收标准，参考前面的建议，自主编排团队、岗位技能和交付流程，给出本批可确认的本地网页交付方案。")
            }
            Design.DialogAction {
                visible: !intakeStatus.busy && !guide.preflight && !guide.canArrange && !guide.catalog.error && !guide.missingAccess && (!guide.bound || !root.requirementId) && guide.width >= 245
                enabled: conversation.canAskPlanner
                readonly property bool recommend: !guide.bound && !guide.needTeam && !guide.needFlow
                text: Design.UiText.get(recommend ? "让 AI 推荐" : "整理需求草稿")
                onClicked: conversation.askPlanner(guide.session, recommend
                    ? "请根据刚才的需求分析和当前可用岗位，推荐最合适的团队和流程，给出绑定预览。保留已有绑定，不要启动。"
                    : "请根据本会话已有的分析和最新项目配置，继续整理需求说明与验收标准，只给需求草稿，暂不执行。")
            }
        }
    }
    readonly property alias deliverySummary: delivery
    property string requirementId:""
    property string projectId:""
    property bool readingDocument: false
    property var employeeDocument: null
    // 只在阅读期间对比同一批次可见任务的快照，不读取消息正文，也不改通知的已读状态。
    readonly property string readingScope: pageActive && delivery?.batch.id &&
        (readingDocument || employeeDocument?.task) ? JSON.stringify([delivery.identity, delivery.batch.id,
            readingDocument ? requirementId : employeeDocument.task, employeeDocument?.digest || ""]) : ""
    property var initialProgress: new Map()
    function taskProgress(task) {
        return JSON.stringify([task.state, task.signal, task.report, task.treeState, task.hasRun])
    }
    onReadingScopeChanged: {
        initialProgress = readingScope ? new Map((delivery.batch.tasks || []).map(t => [t.id, taskProgress(t)])) : new Map()
    }
    readonly property var changedTasks: readingScope
        ? new Set(delivery.rows.filter(t => taskProgress(t) !== initialProgress.get(t.id)).map(t => t.id)) : new Set()
    signal decisionOpened(string session, string project, string requirement, bool browsing)
    function clearDelivery() {
        progressBookmark = null
        hideProgress()
        employeeDocument = null
        if (delivery) delivery.expanded = false
        flowView.close()
        decision.close()
    }
    // 全屏通知只暂时遮住阅读区。真正离开需求（包括从通知跳走）才释放交付内容。
    required property bool pageActive
    onPageActiveChanged: if (!pageActive) clearDelivery(); else Qt.callLater(offerCooperation)
    onVisibleChanged: if (visible && delivery && (delivery.expanded || employeeDocument)) delivery.refresh()
    Design.ConversationFlowView {
        id: flowView
        parent: readingArea
        controller: root.controller
        projectId: root.projectId
        onParticipationRequested: (run, token) => { flowView.close(); decision.show(run, token) }
        onSessionRequested: session => { close(); root.conversationRequested(session,"",null) }
    }
    Design.GraphParticipationDialog {
        id: decision
        runtime: root.runtime
        onConversationOpened: session => root.decisionOpened(session,root.projectId,root.requirementId,root.browsing)
    }
    function keepProjectDraft(project, text) {
        // 新项目创建成功后才移交同一份首条草稿，不自动提交给模型。
        const key = "4:" + project + ":" + project
        if (!ChatImageDrafts.move("start:new-project", "start:" + key)) {
            conversation.failure = Design.UiText.get("图片未能转入项目，原图和文字仍在工作台草稿中。")
            return false
        }
        conversation.startPane.save(key, text)
        return true
    }
    property bool browsing: false
    property var restoreWorkspace: null
    readonly property bool hasConversation: !!conversation.sessionId && conversation.sessionId === controller.currentSessionId
    // 没有可关联的需求时，让对话使用全部宽度，不显示空抽屉。
    readonly property var projectRequirements: visible && !requirementId
        ? (runtime.data.requirements || []).filter(r => r.project === projectId && r.versions?.length) : []
    readonly property bool showRelated: !notificationsOpen && !readingDocument && !employeeDocument && !delivery.expanded && (!!requirementId || projectRequirements.length > 0)
    property var lastRequirement: ({})
    signal requirementRequested(string id)
    signal activityRequested(string id)
    signal projectHomeRequested()
    property bool fromActivity: false
    signal teamRequested()
    signal templatesRequested()
    function rememberTarget() {
        if (projectId) lastRequirement = Object.assign({}, lastRequirement, {[projectId]: requirementId})
    }
    function resumeTarget(project) {
        const candidates = (runtime.data.requirements || []).filter(r => r.project === project && r.versions?.length)
        const remembered = lastRequirement[project]
        if (remembered === "" || candidates.some(r => r.id === remembered)) return remembered
        if (candidates.length < 2) return candidates[0]?.id || ""
        // 重开窗口只定位唯一仍在推进的当前版本，多个批次并行时交给用户选择。
        const active = new Set(runtime.workflowGraphRuns(project).filter(r =>
            !r.sourceRun && r.requirementId && r.requirementVersion === r.latestRevision &&
            [1,2,7].includes(r.state)).map(r => r.requirementId))
        const current = candidates.filter(r => active.has(r.id))
        return current.length === 1 ? current[0].id : ""
    }
    // 旧需求没有冻结图。分工与关联会话共用授权数据，切换内容不重建聊天。
    property bool assignmentsVisible: false
    function toggleRelated(assignments) {
        overview = false
        focusedReading = false
        hideProgress()
        if (!conversationLayout.contextVisible || assignmentsVisible === assignments)
            conversationLayout.toggle()
        assignmentsVisible = assignments
        const viewport = relatedList.contentItem as Flickable
        if (viewport) viewport.contentY = viewport.originY
    }
    onRequirementIdChanged: {
        overview = false
        editingTiles = false
        assignmentsVisible = false
        clearDelivery()
        readingDocument = false
        explanation.checked = false
        const viewport = relatedList.contentItem as Flickable
        if (viewport) viewport.contentY = viewport.originY
    }
    onProjectIdChanged: { overview = false; editingTiles = false; focusedReading = false; clearDelivery(); readingDocument = false }
    readonly property var runtime:controller.teamRuntime
    readonly property bool selecting:conversation.selecting
    readonly property var record:(runtime.data.requirements || []).find(r=>r.id===requirementId && r.project===projectId) || ({})
    readonly property var version:record.versions?.[record.versions.length-1] || ({})
    // 新需求确认后升级同一会话归属，页面同步引用正式需求，不复制历史或丢失草稿。
    function restoreRequirement() {
        const session = conversation.sessionId
        const project = projectId
        const binding = conversation.bindingId
        if (!pageActive || !visible || requirementId || !session || !binding || !project ||
                session !== controller.currentSessionId || project !== controller.currentProjectId) return false
        const id = runtime.configurationRequirement(session)
        if (!id) return false
        // 升级仅限同一项目、同一任职及原会话。新归属无读取权限时仍由选择器清空旧上下文。
        const allowed = runtime.configurationConversationContexts(3, id, project)
        if (!allowed.some(c => c.project === project && c.binding === binding && c.session === session) ||
                project !== projectId || session !== conversation.sessionId || binding !== conversation.bindingId ||
                !pageActive || !visible || requirementId || session !== controller.currentSessionId ||
                project !== controller.currentProjectId) return false
        conversation.preserveIdentity(() => { root.requirementId = id; root.rememberTarget() })
        return true
    }
    Connections {target:root.runtime;function onChanged(){Qt.callLater(root.restoreRequirement)}}
    signal conversationRequested(string session, string task, var anchor)
    signal detailsRequested(string project,string requirement)
    signal resultsRequested()
    signal backRequested()
    signal workspaceRequested()
    signal fileRequested(string path)
    signal imageRequested(var image)
    signal approvalRequested()
    background: Design.GlassBackdrop { id: sky }
    padding: gutter
    topPadding: height < 720 ? 7 : 15
    bottomPadding: height < 720 ? 10 : 24
    contentItem:ColumnLayout {
        spacing:0
        Design.GlassToolbar {
            id: toolbar
            Layout.fillWidth:true
            mode: root.layoutMode
            editing: root.editingTiles
            projectTitle: root.projectTitle || Design.UiText.get("项目工作台")
            phase: delivery.batch.id ? delivery.phase : intakeStatus.badge
            needsAttention: delivery.batch.id ? !!delivery.attention : intakeStatus.attention
            onModePicked: mode => root.switchLayout(mode)
            onLayoutRequested: root.editingTiles = !root.editingTiles
            onWidgetsRequested: grid.addMenu()
            onSettingsRequested: root.glassSettingsRequested()
            onProjectRequested: requirementMenu.popup(toolbar, 0, toolbar.height)
        }
        Design.GlassGrid {
            id: grid
            visible: root.overview
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            editing: root.editingTiles
            onLayoutReset: root.editingTiles = false
            reduced: !Design.InteractionMotion.allowed || !Design.Theme.motionEnabled
            tileContent: Component {
                Design.GlassPanel {
                    id: tile
                    property int tileId: 0
                    sky: root.background
                    Design.GlassCardBody {
                        anchors.fill: parent
                        tileId: tile.tileId
                        requirementCount: !root.controller.previewMode && !root.requirementId &&
                            root.controller.currentProjectId === root.projectId ? root.projectRequirements.length : 0
                        planning: intakeStatus
                        filesReady: heading.deliveryEnabled && heading.indexReady
                        delivery: root.deliverySummary
                        projectTitle: root.projectTitle
                        onAction: (key, task) => root.openCard(key,task)
                    }
                }
            }
        }
        Design.ConversationPageHeader {
            Layout.fillWidth: true
            title: projectHome ? Design.UiText.get("项目主会话") : root.version.name || Design.UiText.get("需求与计划")
            // 项目首页保留两层归属，具体需求与交付仍沿用原有标题。
            readonly property bool projectHome: root.browsing && !root.requirementId
            subtitle: projectHome ? (root.controller.projects.rows.find(r =>
                r.kind === ProjectNavigator.ProjectRow && r.project === root.projectId)?.title || "")
                : root.version.name ? Design.UiText.get("需求与计划") : ""
            id: heading
            deliveryEnabled: !!delivery.batch.id
            projectLabel: deliveryEnabled ? root.projectTitle : ""
            boardOpen: delivery.expanded
            indexOpen: !delivery.expanded && !!root.employeeDocument?.index
            // 终审期间仅开放已有的文件入口，签收后才可打开整批报告索引。
            indexReady: delivery.batch.state === 4 || (!!delivery.batch.deliveryTask &&
                        (!!delivery.gates.length || !!delivery.batch.deliveryOutcome))
            onIndexRequested: {
                if (!root.canReplaceReader()) return
                root.overview = false
                if (delivery.batch.state !== 4) delivery.filesRequested()
                else {
                    delivery.expanded = false
                    root.readingDocument = false
                    root.employeeDocument = {index:true, files:false, batch:delivery.batch.id}
                }
            }
            onBoardRequested: { if (root.canReplaceReader()) { root.overview = false; delivery.expanded = true } }
            progressOpen: root.progressOpen
            progressChanges: root.changedTasks.size
            onProgressRequested: root.toggleProgress()
            workspaceEnabled: root.hasConversation
            contextEnabled: root.showRelated
            contextVisible: conversationLayout.contextVisible && !root.assignmentsVisible
            actionsVisible: true
            projectIndexEnabled: root.browsing && !readingArea.reading && !deliveryEnabled
            onProjectIndexRequested: root.backRequested()
            backLabel: readingArea.reading || root.fromActivity ? Design.UiText.get("返回会话") : root.browsing && !deliveryEnabled ? "" : Design.UiText.get("返回项目工作台")
            onBackRequested: {
                if (root.overview) { root.switchLayout(1);return }
                if (readingArea.reading) {
                    if (!root.canReplaceReader()) return
                    root.employeeDocument = null
                    delivery.expanded = false
                    root.readingDocument = false
                }
                else if (root.fromActivity) root.projectHomeRequested()
                else root.backRequested()
            }
            onWorkspaceRequested: root.workspaceRequested()
            onContextRequested: root.toggleRelated(false)
            onActionsRequested: anchor => requirementMenu.popup(anchor, 0, anchor.height)
        }
        // 阅读面板与会话各保留一个实例；展开和缩窄只调整可见区域，避免销毁草稿及批注。
        Design.ConversationSplitView {
            id:conversationLayout
            visible: !root.overview
            backdrop: root.background
            compactThreshold: 865
            onContextVisibleChanged: if (contextVisible) root.focusedReading = false
            onContextClosed: if (compact && !narrowOpen && root.progressMode) root.progressMode = false
            onCompactChanged: if (!compact) Qt.callLater(root.offerCooperation)
            contextWidth: root.progressMode ? 336 : root.assignmentsVisible ? 464 : 264
            expanded: false
            // 协作区位于阅读区外层，读文档时保持进度；分工详情、全屏阅读仍独占视口。
            contextEnabled: root.showRelated || (root.progressMode && !root.notificationsOpen &&
                !delivery.expanded && !readingArea.expanded && !!delivery.batch.id)
            Layout.fillWidth: true; Layout.fillHeight: true; Layout.minimumWidth: 0
            Design.GlassPanel {
                sky: root.background
                anchors.fill: parent
                minimumCoverage: .8
            }
            Design.ConversationReadingArea {
                id: readingArea
                // 同一阅读区在看板、成果和文档之间复用时，只随页面身份过渡。
                readerKey: delivery.expanded ? "board" : root.employeeDocument?.index ? "index"
                         : root.employeeDocument ? "result/" + root.employeeDocument.task : root.readingDocument ? "requirement" : ""
                readerWidth: 464
                reading: root.readingDocument || !!root.employeeDocument || delivery.expanded
                anchors.fill: parent
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: parent.width < 560 ? 12 : 20
                    anchors.topMargin: heading.projectHome ? 24 : anchors.margins
                    spacing: 8
                    Design.ConversationProgress {
                        id: demandProgress
                        Layout.fillWidth: true
                        Layout.maximumWidth: Design.ChatPreferences.textWidth
                        Layout.alignment: Qt.AlignHCenter
                        // 关联栏收起时仍展示本修订进度。切换项目或撤销需求后立即清空。
                        readonly property var details: root.visible ? root.classicFlow : ({})
                        readonly property var current: {
                            if (!details.id) return {}
                            const names = new Map()
                            // 复用会话已核准的绑定，失去读取权限后立即移除姓名。
                            for (const e of conversation.contexts)
                                if (e.project === root.projectId && e.setup !== 1) names.set(e.binding, e.employeeName)
                            return Presentation.progress(root.runtime.data, root.projectId, details, names, k => Design.UiText.get(k))
                        }
                        visible: !!details.id && root.showRelated
                        summary: current.text || ""
                        attention: !!current.attention
                        action: current.decisionNeeded ? Design.UiText.get("查看详情") : ""
                        onActionRequested: root.detailsRequested(root.projectId, root.requirementId)
                        count: details.jobs?.length ? Design.UiText.get("已完成") + " " + details.complete + "/" + details.jobs.length : ""
                        expanded: conversationLayout.contextVisible && root.assignmentsVisible
                        onToggleRequested: root.toggleRelated(true)
                    }
                    Design.ConversationDelivery {
                        id: delivery
                        // 摘要隐藏后不参与剩余高度分配，留给下方可滚动的交付消息。
                        Layout.fillHeight: false
                        Layout.maximumHeight: implicitHeight
                        visible: !!batch.id
                        Layout.fillWidth: true
                        Layout.maximumWidth: Design.ChatPreferences.textWidth
                        Layout.alignment: Qt.AlignHCenter
                        controller: root.controller
                        projectId: root.projectId
                        requirementId: root.requirementId
                        revision: root.version.revision || 0
                        observing: root.visible && !root.controller.previewMode
                        followThread: root.followThread && !root.controller.previewMode
                        showingProgress: root.progressOpen
                        onProgressRequested: root.toggleProgress()
                        onFilesRequested: {
                            if (!root.canReplaceReader()) return
                            root.overview = false
                            root.hideProgress()
                            root.readingDocument = false
                            root.deliverySummary.expanded = false
                            readingArea.expanded = false
                            root.employeeDocument = {index:true,files:true,batch:batch.id}
                        }
                        onBatchChanged: if (!batch.id) root.hideProgress(); else Qt.callLater(root.offerCooperation)
                        // 看板暂时独占正文区。只在同一批次原本展开过协作栏时恢复，不改变窄窗抽屉偏好。
                        property string restoreProgressFor: ""
                        onExpandedChanged: {
                            if (expanded) {
                                restoreProgressFor = root.progressOpen && !conversationLayout.compact ? batch.id : ""
                                root.hideProgress()
                                root.employeeDocument = null
                                root.readingDocument = false
                                readingArea.expanded = false
                            } else if (restoreProgressFor) {
                                const previous = restoreProgressFor
                                restoreProgressFor = ""
                                Qt.callLater(() => {
                                    if (root.visible && root.pageActive && root.showRelated && !conversationLayout.compact &&
                                        batch.id === previous && !conversationLayout.contextVisible) root.showThreadHome(true)
                                })
                            }
                        }
                        property string selectionBatch: batch.id || ""
                        onSelectionBatchChanged: {
                            selectedTask = ""
                            root.progressBookmark = null
                        }
                        // 没有历史对话时展示目标摘录，不生成假消息，也不重复已显示的对话。
                        goal: !root.hasConversation || root.controller.messages.totalCount === 0
                              ? root.version.description || "" : ""
                        onGoalRequested: { if (!root.canReplaceReader()) return; root.overview = false; if (conversationLayout.compact) root.hideProgress(); delivery.expanded = false; root.employeeDocument = null; root.readingDocument = true }
                        onIdentityChanged: root.clearDelivery()
                        onConversationRequested: (session,task,anchor) => root.conversationRequested(session,task,anchor)
                        // 仅响应用户显式选择。后台任务更新不切走正在阅读的成果，切换成果复用原授权入口。
                        onLocateReport: task => {
                            const current = root.employeeDocument
                            if (!current?.task || current.batch !== batch.id || current.task === task) return
                            const target = rows.find(t => t.id === task)
                            if (target?.report === 1 && target.hasRun === 1) {
                                inspect(task, true)
                                if (root.employeeDocument?.task === task) return
                            }
                            // 无可读成果则返回消息流；不销毁仍有未提交批注的阅读器。
                            const reader = resultLoader.item as Design.TaskDeliverableReader
                            if (reader && !reader.canLeaveForProgress()) {
                                selectedTask = current.task
                                return
                            }
                            root.employeeDocument = null
                            readingArea.expanded = false
                        }
                        onDocumentRequested: (member,task,digest) => {
                            if (conversationLayout.compact) root.hideProgress()
                            root.readingDocument = false
                            delivery.expanded = false
                            root.employeeDocument = {member,task,digest,batch:delivery.batch.id,sourceLabel:delivery.sourceLabel}
                            delivery.selectedTask = task
                        }
                        onFlowRequested: run => {
                            if (conversationLayout.compact) root.hideProgress()
                            flowView.show(run)
                        }
                        onFeedbackRequested: binding => {
                            // 原需求输入框保留草稿，意见只是消息，绝不代替明确放行。
                            root.hideProgress()
                            if (conversation.sessionId) conversation.focusDraft(conversation.sessionId)
                            else conversation.prepareFeedback(binding)
                        }
                        onParticipationRequested: (run,token) => {
                            if (conversationLayout.compact) root.hideProgress()
                            decision.show(run,token)
                        }
                    }
                    Design.FinalDeliveryMessage {
                        // 已有原报告时由对应的员工消息提供双入口，避免重复占据会话顶部。
                        visible: !!source.id && !(graph && source.task && root.deliverySummary.reportCount > 0)
                        Layout.fillWidth: true
                        Layout.maximumWidth: Design.ChatPreferences.textWidth
                        Layout.alignment: Qt.AlignHCenter
                        delivery: root.deliverySummary
                        flow: demandProgress.details
                        openParticipation: root.openParticipation
                        onIndexRequested: files => {
                            if (!root.canReplaceReader()) return
                            root.deliverySummary.expanded = false
                            root.readingDocument = false
                            root.employeeDocument = {index:true,files,batch:root.deliverySummary.batch.id}
                        }
                    }
                Design.ConfigurationConversationPane {
                    id:conversation
                    recoverPromotion: () => root.restoreRequirement()
                    // 已派发批次沿用协作栏。入口只在本机需求助手展示，绝不转发图片到员工会话。
                    planningGuide: !delivery.batch.id && !root.classicFlow.id ? intakeGuide : null
                    Layout.maximumWidth: !sessionId && compactStart && showChoices ? Design.ChatPreferences.textWidth : Infinity
                    Layout.alignment: Qt.AlignHCenter
                    teamSetupAvailable: true
                    // 从首个派发开始显示本批目标和实时阶段，选人只在用户明确需要补充消息时展开。
                    foldRecipients: showActivity || !!delivery.batch.id
                    startHistory: showActivity ? activity : delivery.batch.id ? reportIntroduction : null
                    compactStart: !!delivery.batch.id
                    // 仅在无消息的项目会话展示需求版本，回复后由原消息流接替。
                    readonly property bool showActivity: root.browsing && !root.requirementId && root.projectRequirements.length > 0 && !delivery.batch.id
                    Binding {
                        target: conversation
                        property: "emptyConversationTitle"
                        when: conversation.showActivity
                        value: ""
                    }
                    Binding {
                        target: conversation
                        property: "introduction"
                        when: conversation.showActivity || !!conversation.reportFeed
                        value: conversation.reportFeed ? reportIntroduction : activity
                    }
                    Component {
                        id: activity
                        Item {
                            ListView {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: Math.min(parent.width, Design.ChatPreferences.textWidth)
                                height: parent.height
                                clip: true
                                spacing: 6
                                model: conversation.showActivity ? Tasks.requirements(root.runtime.data, root.projectId)
                                    .sort((a,b) => Date.parse(b.createdAt) - Date.parse(a.createdAt)) : []
                                delegate: Design.RequirementActivityMessage {
                                    required property var modelData
                                    width: ListView.view.width
                                    entry: modelData
                                    onClicked: root.activityRequested(modelData.id)
                                }
                                ScrollBar.vertical: ScrollBar {}
                            }
                        }
                    }
                    reportFeed: root.hasConversation && !!delivery.batch.id ? employeeReports : null
                    Component {
                        id: employeeReports
                        Design.DeliveryReportFeed { delivery: root.deliverySummary }
                    }
                    // 只有团队交付而没有聊天消息时，独立阅读视口从目标开始，避免列表自动贴尾。
                    Component {
                        id: reportIntroduction
                        Item {
                            id: reader
                            // 跳转操作独占底栏。显隐和跳转都按完整视口计算，避免按钮反过来改变判断条件。
                            ScrollView {
                                id: view
                                anchors.fill: parent
                                anchors.bottomMargin: jump.reserved ? jump.height + 4 : 0
                                clip: true
                                contentWidth: availableWidth
                                contentHeight: reports.implicitHeight + 20
                                // 保留从目标读起的初始位置。用户主动跳转后仅在末尾跟随，展开依据不抢滚动。
                                readonly property Flickable area: contentItem as Flickable
                                function jumpToLatest() {
                                    if (!visible || !area) return
                                    area.cancelFlick()
                                    reports.scrollTo(area, area.originY + Math.max(0, contentHeight - reader.height))
                                }
                                // 报告挂载、正文排版和下一节点开始可能跨帧。按最终高度合并定位，避免旧目标遮住运行状态。
                                function followLatest() {
                                    if (jump.active && Design.ChatPreferences.followMode === 1) settleTail.restart()
                                }
                                onContentHeightChanged: followLatest()
                                Timer {
                                    id: settleTail
                                    interval: 48
                                    onTriggered: {
                                        if (!jump.active || !view.visible || !view.area || view.area.moving ||
                                            reports.loadingReports || Design.ChatPreferences.followMode !== 1) return
                                        view.jumpToLatest()
                                    }
                                }
                                // 分帧插入报告时，只有用户明确选择贴尾才跟随。手动上滚立即停止。
                                // 高度收缩也会触发 Flickable 回弹。只让真实输入取消跟随，不把布局变化当成上滚。
                                function pauseFollowing() {
                                    jump.active = false
                                    settleTail.stop()
                                    reports.stopPositioning()
                                }
                                WheelHandler {
                                    target: null
                                    blocking: false
                                    onWheel: event => { view.pauseFollowing(); event.accepted = false }
                                }
                                ScrollBar.vertical.onPressedChanged: if (view.ScrollBar.vertical.pressed) view.pauseFollowing()
                                Connections {
                                    target: view.area
                                    function onDraggingChanged() { if (view.area?.dragging) view.pauseFollowing() }
                                    function onMovementEnded() { view.followLatest() }
                                }
                                Connections {
                                    target: reports
                                    function onReadingStarted() { jump.active = false; reports.stopPositioning() }
                                    function onOpenReportsChanged() { jump.active = false; reports.stopPositioning() }
                                    function onRunKeyChanged() { jump.active = false }
                                    function onLoadingReportsChanged() {
                                        if (!reports.loadingReports) view.followLatest()
                                    }
                                }
                                Design.DeliveryReportFeed {
                                    id: reports
                                    selectionView: view.area
                                    onPositionRequested: target => {
                                        jump.active = false
                                        positionIn(view.area, target)
                                    }
                                    shortViewport: reader.height < 560
                                    y: shortViewport ? 4 : 12
                                    x: (view.availableWidth - width) / 2
                                    width: Math.max(0,Math.min(view.availableWidth - (view.availableWidth >= 600 ? 48 : 16), Design.ChatPreferences.textWidth))
                                    delivery: root.deliverySummary
                                }
                            }
                            Design.DialogAction {
                                id: jump
                                property bool active: false
                                // 滚动边距在当前轮布局完成后再调整，避免显隐与可见高度互相触发。
                                property bool reserved: false
                                onVisibleChanged: settleMargin.restart()
                                Timer { id: settleMargin; interval: 0; onTriggered: jump.reserved = jump.visible }
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                visible: !!view.area && reports.readable && (reports.openReports === 0 || reports.delivery.live) &&
                                    view.contentHeight - reader.height - (view.area.contentY - view.area.originY) > 52
                                text: Design.UiText.get("最新成果") + "  ↓"
                                onClicked: {
                                    // 打开依据仍可回到当前进度，解除历史选中，不收起用户展开的正文。
                                    reports.delivery.selectedTask = ""
                                    reports.delivery.followLatestRequested()
                                    active = true
                                    Qt.callLater(() => { if (jump.active) view.jumpToLatest() })
                                }
                            }
                        }
                    }
                    Binding {
                        target: conversation
                        property: "composerHint"
                        when: !!delivery.batch.id
                        value: Design.UiText.get(delivery.batch.state === 4 ? "接下来，想让团队调整什么？" : "给团队补充要求…")
                    }
                    deliveryProject: !root.requirementId && !delivery.batch.id ? root.projectId : ""
                    onDeliveryOpened: (project,requirement) => { if (project === root.projectId) root.requirementRequested(requirement) }
                    requireExplicitStart: root.browsing
                    restoreWorkspace: root.restoreWorkspace
                    onTeamRequested: root.teamRequested()
                    Layout.fillWidth:true; Layout.fillHeight:true; Layout.minimumHeight:0; Layout.minimumWidth:0
                    controller:root.controller;kind:root.requirementId?3:4;ownerId:root.requirementId || root.projectId;projectId:root.projectId
                    onFileRequested:path=>root.fileRequested(path)
                    onImageRequested:image=>root.imageRequested(image)
                    onApprovalRequested:root.approvalRequested()
                }
                }
            reader: [
            Loader {
                anchors.fill: parent
                active: delivery.expanded
                sourceComponent: delivery.assignments
            },
            Loader {
                anchors.fill: parent
                active: !!root.employeeDocument?.index
                sourceComponent: Design.GraphDeliveryFiles {
                    filesOnly: !!root.employeeDocument?.files
                    delivery: root.deliverySummary
                    onCloseRequested: root.employeeDocument = null
                }
            },
            Loader {
                anchors.fill: parent
                id: resultLoader
                active: !!root.employeeDocument && !root.employeeDocument.index
                sourceComponent: Design.TaskDeliverableReader {
                    id: employeeReader
                    // 覆盖期间轮询暂停，返回时先重新核实当前任务的读取权限。
                    onVisibleChanged: if (visible && root.employeeDocument && !root.employeeDocument.index && !accessCurrent())
                        root.employeeDocument = null
                    controller: root.controller
                    entry: root.employeeDocument || ({})
                    deliveryBatch: entry.batch || ""
                    // 只显示当前绑定批次的真实完成态，不能把员工提交报告当作流程通过。
                    flowComplete: !!deliveryBatch && deliveryBatch === delivery.batch.id && delivery.batch.state === 4
                    inputReady: false
                    canResize: readingArea.canResize
                    expanded: readingArea.expanded
                    onCloseRequested: if (root.canReplaceReader()) root.employeeDocument = null
                    onResizeRequested: readingArea.expanded = !readingArea.expanded
                    Timer {
                        interval: 2000; repeat: true; running: employeeReader.visible
                        onTriggered: if (!employeeReader.accessCurrent()) root.employeeDocument = null
                    }
                }
            },
            Design.RequirementDocumentReader {
                visible: root.readingDocument
                anchors.fill: parent
                expanded: readingArea.expanded
                canResize: readingArea.canResize
                onResizeRequested: readingArea.expanded = !readingArea.expanded
                controller: root.controller; record: root.record
                canQuote: !!conversation.sessionId && root.controller.currentSessionId === conversation.sessionId
                          && conversation.inputReady && root.controller.projects.writable
                onQuoteRequested: reference => {
                    if (conversation.appendDraftReference(reference)) root.readingDocument = false
                }
                onCloseRequested: root.readingDocument = false
            }]
            }
            contextContent: [
            Loader {
                anchors.fill: parent
                active: root.progressOpen && !!root.deliverySummary.batch.id
                sourceComponent: Design.ThreadProgressPane {
                    background: Rectangle { color: conversationLayout.compact ? Design.Theme.sidebar : "transparent" }
                    bookmark: root.progressBookmark
                    onRemember: position => root.progressBookmark = position
                    delivery: root.deliverySummary
                    projectTitle: root.projectTitle
                    changedTasks: root.changedTasks
                    onCloseRequested: root.hideProgress()
                }
            },
            Pane {
                visible: !root.progressMode
                anchors.fill:parent;padding:16
                background:Rectangle {color:conversationLayout.compact ? Design.Theme.sidebar : "transparent"}
                contentItem:ColumnLayout {
                    spacing: 8
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        Design.InterfaceLabel {
                            Layout.fillWidth: true
                            text: Design.UiText.get(root.assignmentsVisible ? "团队分工" : "关联会话")
                            color: Design.Theme.text
                            font.pixelSize: Design.Theme.captionSize
                            elide: Text.ElideRight
                        }
                        Design.DialogAction {
                            id: explanation
                            visible: !root.assignmentsVisible && !!root.record.id
                            quiet: true
                            checkable: true
                            text: Design.UiText.get(checked ? "收起说明" : "说明")
                            font.pixelSize: Design.Theme.captionSize
                            ToolTip.text: Design.UiText.get("查看说明与计划阶段")
                            ToolTip.visible: hovered
                        }
                        Design.IconButton {
                            iconName: "right"
                            tooltip: Design.UiText.get("收起") + " · " + Design.UiText.get(root.assignmentsVisible ? "团队分工" : "关联会话")
                            onClicked: conversationLayout.closeContext()
                        }
                    }
                    ScrollView {
                        id: relatedList
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        contentWidth: availableWidth
                        clip: true
                        ColumnLayout {
                            width: relatedList.availableWidth
                            Design.ProjectContextSummary {visible: !root.assignmentsVisible; Layout.fillWidth:true;runtime:root.runtime;projectId:root.projectId;onEditRequested:routing.begin(0)}
                            spacing: 12
                            Design.InterfaceLabel {
                                visible: explanation.visible && explanation.checked
                                Layout.fillWidth: true
                                text: Design.UiText.get("需求文档、审核与任务仍保留原版本归属；在会话中讨论，确认后进入实施。")
                                wrapMode: Text.Wrap
                                color: Design.Theme.secondary
                                font.pixelSize: Design.Theme.captionSize
                            }
                            // 多需求项目保留直接切换入口，不必退出会话返回看板。
                            Design.DialogAction {
                                visible: !root.assignmentsVisible && !!root.requirementId
                                text: Design.UiText.get("新建需求")
                                quiet: true
                                enabled: root.controller.projects.writable
                                onClicked: root.requirementRequested("")
                            }
                            Repeater {
                                model: root.assignmentsVisible ? [] : root.projectRequirements
                                delegate: Design.ConversationRelatedItem {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    text: modelData.versions[modelData.versions.length-1].name
                                    caption: Design.UiText.get("需求与计划")
                                    onClicked: root.requirementRequested(modelData.id)
                                }
                            }
                            Design.RequirementRelatedConversations {
                                parentDetails: demandProgress.details
                                openParticipation: root.openParticipation
                                Layout.fillWidth: true
                                runtime: root.runtime
                                projectId: root.projectId
                                requirementId: root.requirementId
                                revision: root.version.revision || 0
                                mainConversation: !!root.record.id
                                assignments: root.assignmentsVisible
                                showPlan: root.assignmentsVisible || explanation.checked
                                onMainRequested: {
                                    if (conversationLayout.compact) conversationLayout.closeContext()
                                    conversation.focusDraft(conversation.sessionId)
                                }
                                onConversationRequested: (session, task, anchor) => root.conversationRequested(session, task, anchor)
                            }

                        }
                    }
                }
            }]
        }
    }
    Design.ContextMenu {
        id:requirementMenu
        Design.ContextMenuItem { text:Design.UiText.get("返回项目索引");onTriggered: if (root.canReplaceReader()) root.backRequested() }
        Design.ContextMenuItem { visible: heading.projectIndexEnabled && heading.lineWidth < 760; text: Design.UiText.get("项目需求"); onTriggered: if (root.canReplaceReader()) root.backRequested() }
        Design.ContextMenuItem {
            visible: heading.deliveryEnabled && heading.lineWidth < 600 && !heading.boardOpen
            text: Design.UiText.get("任务看板")
            onTriggered: heading.boardRequested()
        }
        // 窗口收窄后“成果”仍指本批。只有明确选择全部项目成果才离开会话。
        Design.ContextMenuItem {
            visible: heading.deliveryEnabled && heading.lineWidth < 600 && !heading.indexOpen
            enabled: heading.indexReady
            Accessible.description: heading.indexHint
            text: Design.UiText.get("交付成果")
            onTriggered: heading.indexRequested()
        }
        Design.ContextMenuItem { visible: heading.deliveryEnabled; text: Design.UiText.get("全部项目成果"); onTriggered: if (root.canReplaceReader()) root.resultsRequested() }
        Design.ContextMenuItem {
            visible: heading.deliveryEnabled && heading.indexReady
            text: Design.UiText.get("交付文件索引")
            onTriggered: delivery.filesRequested()
        }
        Design.ContextMenuItem { visible: heading.deliveryEnabled; text: Design.UiText.get("打开完整流程图"); onTriggered: if (root.canReplaceReader()) delivery.flowRequested(delivery.batch.id) }
        Design.ContextMenuItem { visible: heading.deliveryEnabled && root.showRelated; text: Design.UiText.get("关联会话"); onTriggered: root.toggleRelated(false) }
        Design.ContextMenuItem {text:Design.UiText.get("项目团队与流程");onTriggered: if (root.canReplaceReader()) routing.begin(0)}
        Design.ContextMenuItem {text:Design.UiText.get("按流程执行");visible:!!root.record.id && !delivery.batch.id;onTriggered:routing.begin(2)}
        Design.ContextMenuItem {
            visible: !root.overview && conversation.contexts.length > 1 && (root.hasConversation || !!delivery.batch.id)
            text: Design.UiText.get("切换员工")
            onTriggered: if (root.canReplaceReader()) conversation.chooseAgain()
        }
        Design.ContextMenuItem {text:Design.UiText.get("新建需求"); enabled:root.controller.projects.writable; onTriggered: if (root.canReplaceReader()) root.requirementRequested("")}
        // 文档管理只保留在菜单中，阅读仍由消息内的成果入口承接。
        Design.ContextMenuItem {text:Design.UiText.get("需求文档");visible:!!root.record.id;enabled:!!root.record.id;onTriggered:delivery.goalRequested()}
        Design.ContextMenuItem {text:Design.UiText.get("需求文档与任务");visible:!!root.record.id;enabled:!!root.record.id;onTriggered: if (root.canReplaceReader()) root.detailsRequested(root.projectId,root.requirementId)}
    }

}
