pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import ExAgent.Chat
import QtQuick.Dialogs
import "components/DesktopCommands.js" as DesktopCommands
import "components/WorkspaceCommands.js" as WorkspaceCommands
import "components/ConversationTaskNavigation.js" as TaskNavigation

Design.WorkbenchWindow {
    id: window
    required property QtObject controller
    // 命令与按钮复用同一控制器、草稿、工作区和页面守卫。
    readonly property WorkspaceController commandWorkspace: workspaceController
    readonly property var desktopHandlers: Object.assign({},
        DesktopCommands.create(window, controller, settingsPage, navigation, consoleWindow, dock, projectWorkbench,
                               AppearanceRegistry, ChatConfiguration, EditorDisplayPreferences, TerminalPreferences, browserPane),
        WorkspaceCommands.create(controller, workspaceController, filePanel))
    readonly property string desktopCommandCatalog: JSON.stringify(desktopHandlers)
    // 自然语言只预填项目名，提交与导航仍走原项目对话框。
    function suggestProject(name: string): bool {
        if (!controller.projects.writable || controller.previewMode || !sidebar || !name.trim() || name.length > 120)
            return false
        sidebar.createProject(null, name)
        return true
    }
    function desktopCommand(name: string, payload: string): string {
        if (!Object.prototype.hasOwnProperty.call(desktopHandlers, name))
            return JSON.stringify({failure:"此桌面命令不可用。"})
        try {
            return JSON.stringify(desktopHandlers[name].call(JSON.parse(payload)))
        } catch (err) {
            console.warn("桌面命令执行异常", name)
            return JSON.stringify({failure:"桌面命令结果待核对，请勿自动重放。"})
        }
    }
    readonly property bool disclosureMotionSuppressed: Design.InteractionMotion.suppressed
    readonly property int activeDisclosureMotions: Design.InteractionMotion.activeCount
    width: 1440
    height: 900
    minimumWidth: 740
    minimumHeight: 560
    visible: true
    flags: Qt.Window | (Qt.platform.os === "osx" ? Qt.ExpandedClientAreaHint | Qt.NoTitleBarBackgroundHint : 0)
    topPadding: 0
    property string diagnosticLabel: ""
    title: diagnosticLabel ? "Pini Agent · " + diagnosticLabel : "Pini Agent"
    color: Design.Theme.background
    font.family: Design.Theme.font
    // 跨模块返回正文时统一退出团队页，避免已打开的会话被隐藏面板遮住。
    Design.ConversationOrigin {
        id: origin
        controller: window.controller
    }
    function returnFromSession() {
        if (!projectWorkbench.canNavigate(() => window.returnFromSession())) return
        const from = origin.available ? origin.source : null
        return origin.duringTransfer(from, () => restoreSource(from))
    }
    function restoreSource(from) {
        origin.clear()
        if (from?.member) {
            // 先核对原团队成员仍可见，再经员工会话原入口恢复授权上下文。
            const members = controller.teamRuntime.employeeOverview(from.filter, from.team)
            if (members.some(person => person.id === from.member)) {
                teamWorkbench.projectId = from.filter
                teamWorkbench.teamId = from.team
                teamWorkbench.showMember(from.member)
                teamContext = currentContext()
                teamMode = true
                teamWorkbench.refresh()
                teamWorkbench.showMember(from.member)
                return
            }
        } else if (from && canEnterConversation(from.project)) {
            showRequirementConversation(from.project, from.requirement, from.browsing)
            return
        }
        controller.openProject(controller.currentProjectId, controller.currentWorkspaceId)
    }
    function revealConversation() { origin.clear(); requirementMode=false; notificationMode=false; libraryMode=false; teamMode=false; dock.showPanel("chat") }
    property bool requirementMode:false
    property string requirementContext:""
    // 项目入口只恢复本项目已明确的需求。没有唯一归属时留给用户选择，工作区、项目组仍走资源页。
    function canEnterConversation(project) {
        const row = controller.projects.rows.find(item => item.project === project && item.kind === ProjectNavigator.ProjectRow)
        return !!row && project !== "inbox" && !row.sampleGroup && row.organizationKind !== 2 && controller.projects.writable
    }
    // 键盘和读屏激活不会触发菜单外部的鼠标按下，切页时主动收回导航浮层。
    function dismissNavigationMenus() {
        if (teamNavigationMenu.visible) teamNavigationMenu.close()
        if (connectionsMenu.visible) connectionsMenu.close()
    }
    function enterProject(project, workspace) {
        dismissNavigationMenus()
        if (workspace || !canEnterConversation(project)) {
            showProject(project, workspace)
            return
        }
        if (requirementMode && requirementWorkspace.projectId === project) { notificationMode = false; return }
        showRequirementConversation(project, requirementWorkspace.resumeTarget(project), true)
    }
    function restoreProjectConversation() {
        // 启动只接管尚未选择会话的普通项目。预览、外部唤起和已选择的界面均保留原入口。
        const project = controller.currentProjectId
        if (!projectWorkbench.defaultLanding || !canEnterConversation(project) || controller.previewMode || controller.currentSessionId ||
                requirementMode || teamMode || libraryMode || notificationMode || !projectWorkbench.visible) return
        requirementWorkspace.restoreWorkspace = controller.currentWorkspaceId || ""
        requirementWorkspace.fromActivity = false
        requirementWorkspace.browsing = true
        requirementWorkspace.projectId = project
        requirementWorkspace.requirementId = requirementWorkspace.resumeTarget(project)
        requirementWorkspace.rememberTarget()
        requirementMode = true
        requirementContext = currentContext()
    }
    // 模式交接期间不激活普通会话，避免先读取上一个会话的收件箱和工作台。
    property bool changingPage: false
    function showRequirementConversation(project,requirement, browsing = false, fromActivity = false) {
        dismissNavigationMenus()
        if(!projectWorkbench.canNavigate(function(){window.showRequirementConversation(project,requirement,browsing,fromActivity)}))return;
        changingPage = true
        try {
            window.revealConversation();
            controller.openProject(project, "");
            if (controller.currentProjectId !== project) return
            requirementWorkspace.restoreWorkspace = null
            requirementWorkspace.fromActivity = fromActivity
            requirementWorkspace.browsing = browsing
            requirementWorkspace.projectId=project;
            requirementWorkspace.requirementId=requirement;
            requirementWorkspace.rememberTarget()
            requirementMode=true;
            // 显示需求页会同步恢复其原会话。以恢复后的宿主上下文为准，避免迟到的通知将页面关闭。
            requirementContext=currentContext();
        } finally { changingPage = false }
    }
    property bool notificationMode:false
    function showNotifications() {
        dismissNavigationMenus()
        if(!projectWorkbench.canNavigate(function(){window.showNotifications()}))return
        // 通知临时覆盖当前会话，关闭后沿用原消息位置、草稿与辅助区。
        if (notificationMode) { notificationMode = false; return }
        notificationMode = true
        notificationWorkspace.begin()
        dock.showPanel("chat")
    }
    property bool teamMode: false
    // 窄屏共享临时图标栏，不把收起状态写入项目布局。
    property bool navigationExpanded: false
    // 预览临时借用会话右侧空间，不修改用户保存的停靠树或导航宽度。
    property bool previewDockOpen: false
    readonly property bool previewDockAllowed: width >= 1132 && !dock.arranging && !dock.customized
    onPreviewDockAllowedChanged: if (!previewDockAllowed) previewDockOpen = false
    function togglePluginLibrary() {
        if (previewDockAllowed) previewDockOpen = !previewDockOpen
        else showSettings(6)
    }
    readonly property bool compactWindow: (width < 1132 || previewDockOpen) && !dock.arranging && !dock.customized
    readonly property bool compactRail: compactWindow && !navigationExpanded
    onCompactWindowChanged: navigationExpanded = false
    function toggleNavigation() {
        if (compactWindow) {
            navigationExpanded = !navigationExpanded
            if (navigationExpanded) dock.showPanel("navigation")
        }
        else dock.togglePanel("navigation")
    }
    property bool libraryMode: false
    function showWorkflowLibrary() {
        dismissNavigationMenus()
        if (!projectWorkbench.canNavigate(function(){ window.showWorkflowLibrary() })) return
        // 先固定目标再显示面板，防止旧流程会话在显示瞬间把宿主切回上一项目。
        const target = controller.currentProjectId
        changingPage = true
        try {
            requirementMode = false
            notificationMode = false
            teamMode = false
            flowLibrary.begin(target)
            libraryMode = true
            dock.showPanel("chat")
        } finally { changingPage = false }
    }
    function openLibraryFlow(project,mode,version,run){requirementMode=false;if(!projectWorkbench.canNavigate(function(){window.openLibraryFlow(project,mode,version,run)}))return;libraryMode=false;teamMode=false;controller.openProject(project, "");dock.showPanel("chat");projectWorkbench.openDesigner(mode,version,run)}
    property string teamContext: ""
    function currentContext() { return JSON.stringify([controller.currentProjectId,controller.currentWorkspaceId,controller.currentSessionId]) }
    // 同一上下文的标题、语言或数据刷新不能把用户带离团队页。
    function leaveTeamsOnContextChange() {
        if (filesContext !== currentContext()) filesContext = ""
        // 独立宿主的会话切换通知可能晚于选择动作。只保留当前项目内已成功恢复的同一会话。
        if (requirementMode && (requirementWorkspace.selecting ||
                (requirementWorkspace.projectId === controller.currentProjectId && requirementWorkspace.hasConversation)))
            requirementContext = currentContext()
        else if(requirementMode && requirementContext!==currentContext())requirementMode=false;
        // 员工工作台显式选择任职会话时留在员工页；其他导航仍沿用原有离开规则。
        if (teamMode && teamWorkbench.conversationSelecting) { teamContext=currentContext(); return }
        if (teamMode && teamContext !== currentContext()) teamMode=false
    }
    function showTeams(projectOnly, chosenTeam = "") {
        if (!projectWorkbench.canNavigate(function(){ window.showTeams(projectOnly, chosenTeam) })) return
        const target = projectOnly ? controller.currentProjectId : ""
        if (chosenTeam) {
            // 菜单打开后团队可能已被移除，确认目标仍有效再离开当前页面。
            const directory = controller.directory
            directory.reload()
            if (directory.error || !(directory.data.teams || []).some(t => t.id === chosenTeam)) {
                sidebar.navigationError = directory.error || "原会话当前不可用"
                return
            }
            if (teamMode && !notificationMode && !libraryMode && teamWorkbench.teamId === chosenTeam &&
                    teamWorkbench.projectId === target && teamWorkbench.workMode === 3 && !teamWorkbench.membersOpen) return
            teamWorkbench.selectTeam(chosenTeam)
        }
        changingPage = true
        try {
            requirementMode = false
            notificationMode = false
            libraryMode = false
            teamContext = currentContext()
            teamWorkbench.projectId = target
            teamMode = true
            dock.showPanel("chat")
            dock.showPanel("navigation")
            teamWorkbench.begin(!!chosenTeam)
            teamContext = currentContext()
        } finally { changingPage = false }
    }
    function showProject(project, workspace) {
        dismissNavigationMenus()
        if (!projectWorkbench.canNavigate(() => window.showProject(project, workspace))) return
        teamMode = false
        controller.openProject(project, workspace || "")
        dock.showPanel("navigation")
        projectWorkbench.indexRequested = true
        projectWorkbench.showOverview()
        window.revealConversation()
    }
    function openProjectRequirement(project, requirement) { showRequirementConversation(project,requirement); }
    function openProjectExecution(project, workflow, workspace, task) {
        if (!projectWorkbench.canNavigate(function(){ window.openProjectExecution(project, workflow, workspace, task); })) return;
        // 与需求关联区使用同一个授权解析器。没有可打开的原回合时保留原执行详情。
        const target = TaskNavigation.resolve(controller.teamRuntime, project, workflow, task || "")
        if (target.session) {
            openRelatedConversation(target.session, target.task, target.anchor)
            return
        }
        controller.openProject(project, workspace);
        window.revealConversation();
        projectWorkbench.openExecution(workflow, task || "");
    }
    function conversationSource() {
        if (requirementMode) return { project: requirementWorkspace.projectId,
            requirement: requirementWorkspace.requirementId, browsing: requirementWorkspace.browsing,
            threadRevision: requirementWorkspace.version.revision }
        return origin.available ? origin.source : null
    }
    function openRelatedParticipation(task, preview) {
        // 打开人工验收会同步切换会话并触发 participationOpened，必须在切换前取来路。
        const from = conversationSource()
        const result = controller.teamRuntime.openHumanParticipation(task)
        if (!result.error && result.session && result.session === controller.currentSessionId)
            origin.remember(from?.requirement ? Object.assign({}, from, {threadTask: task}) : from, result.session)
        // 切换后只展示点击时的原请求。期间用户切走或版本变化时不打开其他轮次。
        if (preview && result.session && result.request === preview.request) Qt.callLater(() => {
            if (controller.currentSessionId !== result.session) return
            const ctx = controller.teamRuntime.participationContext(result.session)
            if (ctx.id === preview.request && ctx.task === task && ctx.state !== 4 &&
                    ctx.revision === ctx.currentRevision && (!preview.digest || ctx.reportDigest === preview.digest))
                transcript.documentLinks.showAcceptance(ctx, preview.files)
        })
        return result
    }
    // 同步切换期间标记明确的目标，避免默认贴底和任务定位争抢首帧。
    property string locatingSession: ""
    function openRelatedConversation(session, task, anchor) {
        const from = conversationSource()
        const source = task && from?.requirement ? Object.assign({}, from, {threadTask: task}) : from
        window.selectSessionSafely(session, () => {
            origin.remember(source, session)
            // 同一会话内切换任务不会触发会话变更，先放下旧成果再定位，避免回跳到上一条消息。
            if (task) sessionReading.closeReader(false)
            sessionContext.selectTask(task)
            if (transcriptContainer.compact) transcriptContainer.closeContext()
            if (anchor) transcript.seekMessage(anchor, task)
        }, anchor && anchor.session === session && !!anchor.message && anchor.position >= 0, source)
    }
    function selectSessionSafely(session, after, locating = false, source = null) {
        if(!projectWorkbench.canNavigate(function(){window.selectSessionSafely(session,after,locating,source)}))return false;
        return origin.duringTransfer(source, () => switchSession(session, after, locating))
    }
    function switchSession(session, after, locating) {
        dismissNavigationMenus()
        // 同一员工的多个任务共享消息模型。授权解析后只定位回复，不清空并重新创建全部消息行。
        if (controller.previewMode || controller.currentSessionId !== session) {
            locatingSession = locating ? session : ""
            try { controller.selectSession(session) }
            finally { locatingSession = "" }
        }
        if(controller.currentSessionId!==session)return false;
        window.revealConversation();
        if(after)after();
        return true;
    }
    function showSettings(category) {
        dismissNavigationMenus()
        if (!projectWorkbench.canNavigate(function(){ window.showSettings(category); })) return;
        window.previewDockOpen = false
        settingsPage.begin(category);
    }
    Connections {
        target:window.controller.teamRuntime?.triggers ?? null
        function onConversationOpened(){window.revealConversation()}
    }
    Connections {
        target: window.controller.teamRuntime
        function onParticipationOpened() {
            window.revealConversation()
            // 仅用户进入本事项后再定位输入，异步切换到其他会话时不抢焦点。
            transcriptContainer.prepareReply(window.controller.currentSessionId)
        }
    }
    property bool layoutReady: false
    property bool editorCloseApproved: false
    WorkspaceController { id: workspaceController; onExitRequested: { editorExit.open(); window.raise(); window.requestActivate() } }
    Design.GlobalNavigation {
        id: navigation
        chat: window.controller; workspace: workspaceController; terminals: consoleWindow
        beforeNavigate: action => projectWorkbench.canNavigate(action)
        // 前台点击搜索和通知时直接更新页面，后台唤起才请求系统切换窗口。
        onActivateHost: if (!window.active) { window.raise(); window.requestActivate() }
        onInboxRequested:window.showNotifications()
        onRevealChat: window.revealConversation()
        onEmployeeNoticeVisited: entry => {
            const target = TaskNavigation.forNotice(window.controller.teamRuntime, entry)
            if (!target?.anchor) return
            window.revealConversation()
            if (target.task) sessionReading.closeReader(false)
            sessionContext.selectTask(target.task)
            transcript.seekMessage(target.anchor, target.task)
        }
        onCurrentNoticeVisited: {
            window.notificationMode = false
            if (window.scopedConversation && !window.canShowConversationFiles) window.revealConversation()
            else dock.showPanel("chat")
        }
        onRevealFiles: window.revealFiles()
        onApprovalRequested: token => agentApproval.present(token)
        onTeamTargetRequested: row => {
            window.showTeams(false)
            if (row.member) teamWorkbench.openEmployee(row.member,row.project || "",row.task || "")
            else teamWorkbench.filterTeam(row.team)
        }
    }
    Design.AgentApprovalDialog { id: agentApproval; controller: window.controller }
    Design.WorkspaceActivityDialog {
        id: workspaceActivity
        terminalRows: consoleWindow.activityRows
        onOpenTerminal: id => { close(); consoleWindow.openActivityTab(id) }
        agent: window.controller.agent
        onOpenRun: (session, run, token) => {
            if (token && !agent.requestPending(session, run, token)) { refresh(); return }
            window.selectSessionSafely(session,function(){
                workspaceActivity.close();
                // 保存草稿期间执行可能已结束，审批弹出前再核对一次原回合。
                if(token && window.controller.agent.requestPending(session,run,token))agentApproval.present(token);
            })
        }
    }
    Design.ConversationTransferDialog { id: transferDialog; controller: window.controller }
    Design.SessionConsoleWindow {
        id: consoleWindow
        agent: window.controller.agent
        workspace: window.controller.workspacePath
        onReturnRequested: conversation => {
            window.selectSessionSafely(conversation,function(){
                consoleWindow.close();
                window.raise();
                window.requestActivate();
            })
        }
    }
    Design.MobileAccessDialog { id: mobileDialog; controller: window.controller }
    Design.SshWorkspaceDialog { id: sshDialog; controller: window.controller; onTerminalRequested: spec => {const error=consoleWindow.launchRemote(spec);if(error)sshDialog.errorText=error} }
    Design.BotManagerDialog { id: botDialog; controller: window.controller; onConversationOpened: window.revealConversation() }
    Design.PluginManagerDialog { id: pluginDialog; controller: window.controller; onConfigureRequested: route => window.configureBuiltin(route) }
    Design.NetworkWorkersDialog { id: networkWorkersDialog; controller: window.controller }
    Design.SupervisionDialog { id: supervisionDialog; controller: window.controller; onNetworkRequested: networkWorkersDialog.open(); onConversationOpened: window.revealConversation() }
    Design.SessionMailDialog { id: mailDialog; controller: window.controller }
    Binding { target: Design.ChatPreferences; property: "projectId"; value: window.controller.currentProjectId }
    Design.ChatMenu {
        id: chatMenu; controller: window.controller
        onSharingRequested: mobileDialog.begin(true)
        onMailRequested: mailDialog.begin()
        onOrganizeRequested: transferDialog.begin()
        onAttachRequested: {
            imageAttachment.target = imageAttachment.locationKey()
            imageAttachment.open()
        }
        onTerminalContinueRequested: consoleWindow.continueChat()
    }
    Design.AgentHistoryDialog {
        id: agentHistory; backend: consoleWindow.historyBackend; workspace: window.controller.workspacePath
        onHistoryChatRequested: source => { if(window.controller.importTerminalConversation(source))window.revealConversation() }
    }
    Design.TeamWorkspaceDialog { id: teamWorkspace; controller: window.controller; onRuntimeRequested: teamRun.open(); onClosed: { teamWorkbench.refresh(); requirementWorkspace.intakeCatalogChanged() } }
    Design.TeamRunDialog { id: teamRun; controller: window.controller; configuration: teamWorkspace.configuration; onSessionOpened: { window.teamMode=false; window.revealConversation() } }
    Design.AgentCenterMenu {
        id: agentCenterMenu; controller: window.controller
        onTeamRequested: window.showTeams(false)
        onHistoryRequested: agentHistory.open()
        onSettingsRequested: window.showSettings(5)
        onActivityRequested: workspaceActivity.begin()
        onBotsRequested: botDialog.begin()
        onSupervisionRequested: supervisionDialog.begin()
    }
    Design.WorkspaceMenu {
        id: workspaceMenu
        hasWorkspace: !!workspaceController.rootPath
        canChooseDirectory: window.controller.projects.writable && !window.controller.previewMode && !!window.controller.currentProjectId
        onDirectoryRequested: filePanel.chooseWorkspace()
        onFilesRequested: window.revealFiles()
        onBrowserRequested: dock.showPanel("browser")
        onAgentBrowserRequested: window.openAgentBrowser()
        onTerminalRequested: consoleWindow.showConsole()
        onAgentLaunchRequested: consoleWindow.showAgentLauncher()
        onTasksRequested: sidebar.showTasks()
        onLayoutRequested: window.showSettings(1)
    }
    // 岗位或流程切换到非会话页时，控制器可能仍保留上一会话，不向其写入网页内容。
    readonly property bool browserImagesPending: {
        const revision = ChatImageDrafts.revision
        const owner = "session:" + controller.currentSessionId
        return !!controller.currentSessionId && (ChatImageDrafts.busy(owner) ||
            !!ChatImageDrafts.error(owner) || ChatImageDrafts.previews(owner).length > 0)
    }
    readonly property bool browserScopeHidden: (scopedConversation && !canShowConversationFiles) || browserImagesPending
    onBrowserScopeHiddenChanged: {
        if (browserScopeHidden && Design.AgentBrowserPlugin) Design.AgentBrowserPlugin.stop()
    }
    function openAgentBrowser() {
        Design.AgentBrowserPlugin.refresh()
        if (!browserScopeHidden && Design.AgentBrowserPlugin.state === Design.AgentBrowserPlugin.Running)
            Design.AgentBrowserPlugin.start(window.controller)
        else if (Design.AgentBrowserPlugin.state !== Design.AgentBrowserPlugin.Changing)
            browserConfirmation.open()
    }
    Design.WorkbenchConfirmDialog {
        id: browserConfirmation
        readonly property bool missing: Design.AgentBrowserPlugin.state === Design.AgentBrowserPlugin.Missing
        readonly property bool unavailable: window.browserScopeHidden || !window.controller.projects.writable || window.controller.previewMode
        title: "Agent 浏览器"
        message: missing ? "请先安装可信的本机插件，再重新打开。" :
            window.browserImagesPending ? "当前会话有图片附件。请先处理附件，再打开浏览器。" :
            unavailable ? "请先切换到可写的本机会话。" :
            "将打开独立的临时窗口。只在你确认后把选中的页面信息写入当前会话的空草稿，仍需手动发送。"
        contextText: missing ? Design.AgentBrowserPlugin.installPath :
            !unavailable && window.controller.currentSessionId ?
            [window.controller.projectName, window.controller.sessionTitle || "新会话"].filter(Boolean).join("  /  ") : ""
        detail: missing || unavailable ? "" : Design.AgentBrowserPlugin.reason ||
            (window.controller.currentSessionId ?
            "请确认会话权限与已有附件。浏览器每步需确认，切换会话将清除临时浏览数据。" : "当前未选择会话，仅可手动浏览。")
        primaryText: missing || unavailable ? "知道了" : "启用并打开"
        onPrimaryRequested: {
            close()
            if (!missing && !unavailable) Design.AgentBrowserPlugin.start(window.controller)
        }
    }
    Connections {
        target: Design.AgentBrowserPlugin
        function onChanged() {
            if (Design.AgentBrowserPlugin.state === Design.AgentBrowserPlugin.Failed && !browserFailure.visible)
                browserFailure.open()
        }
        // 仅展开原会话；沿用设计器离开确认，不切换项目、不发送草稿。
        function onDraftPrepared() {
            if (window.visibility === Window.Minimized) window.showNormal()
            const original = window.currentContext()
            function revealDraft() {
                if (original !== window.currentContext() || !window.controller.currentSessionId ||
                    window.browserScopeHidden || window.controller.previewMode) return
                window.notificationMode = false
                if (!window.scopedConversation) window.revealConversation()
            }
            if (projectWorkbench.canNavigate(revealDraft)) revealDraft()
            window.raise()
            window.requestActivate()
        }
    }
    Design.WorkbenchConfirmDialog {
        id: browserFailure
        title: "Agent 浏览器"
        message: Design.AgentBrowserPlugin.reason
        primaryText: "知道了"
        onPrimaryRequested: close()
    }
    // 内置贡献只选择稳定的配置路由，具体设置仍归各专业模块，禁止执行任意QML或宿主方法。
    function configureBuiltin(route) {
        const categories={appearance:0,layout:1,chat:2,editor:3,language:3,terminal:4,agent:5}
        if (categories[route] !== undefined) {window.showSettings(categories[route]);return}
        settingsPage.finish()
        if(route==="agentBrowser")window.openAgentBrowser()
        else if(route==="lan")nodeDialog.open()
        else if(route==="ssh")sshDialog.begin()
        else if(route==="bots")botDialog.begin()
        else if(route==="teams")window.showTeams(false)
        else if(route==="network")networkWorkersDialog.open()
        else if(route==="mobile")mobileDialog.begin()
        else if(route==="sharing")mobileDialog.begin(true)
        else if(route==="supervision")supervisionDialog.begin()
        else if(route==="files")window.revealFiles()
        else if(route==="history")agentHistory.open()
        else if(route==="activity")workspaceActivity.begin()
        else if(route==="mail")mailDialog.begin()
        else if(route==="tasks")sidebar.showTasks()
    }
    Design.NodeNetworkDialog { id: nodeDialog; controller: window.controller; onCollaborationRequested: networkWorkersDialog.open() }
    Design.TeamNavigationMenu {
        id: teamNavigationMenu
        directory: window.controller.directory
        onChosen: teamId => window.showTeams(false, teamId)
        onManageRequested: teamWorkspace.begin("")
    }
    Design.ConnectionsMenu {
        id: connectionsMenu; controller: window.controller
        onMobileRequested: mobileDialog.begin()
        onSharingRequested: mobileDialog.begin(true)
        onSshRequested: sshDialog.begin()
        onNodesRequested: nodeDialog.open()
    }
    Design.DeveloperToolsMenu { id: developerMenu; controller: window.controller }
    Design.SettingsPage {
        id: settingsPage; anchors.fill: parent; anchors.topMargin: titleBar.height; z: 50
        controller: window.controller; workspace: workspaceController; layoutHost: dock
        onDeveloperToolsRequested: anchor => developerMenu.popup(anchor, anchor.width + 6, -developerMenu.implicitHeight)
        onImageSequenceRequested: imageFolder.open()
        onBuiltinConfigurationRequested: route => window.configureBuiltin(route)
    }
    Connections {
        target: Design.WorkbenchPreferences
        function onDeveloperModeChanged() {
            if (Design.WorkbenchPreferences.developerMode === 1) return
            developerMenu.close()
            const sample = window.controller.projects.rows.some(row => row.session === window.controller.currentSessionId && row.sample)
            if (window.controller.previewMode || sample) {
                // 离开展示模式回到项目工作台，不隐式选择或创建聊天。
                window.controller.openProject("inbox")
            }
        }
    }
    Design.BlockWindowManager { id: blockWindows; controller: window.controller; hostWindow: window }
    // 历史菜单仍只保存到会话记录。只有输入框明确添加的图片才随本条消息发送。
    FileDialog {
        id: imageAttachment
        property string target
        // 只读预览可能沿用原会话 ID，因此项目和当前预览资源也必须保持一致。
        function locationKey() {
            const chat = window.controller
            return JSON.stringify([chat.currentProjectId, chat.currentSessionId, chat.previewMode, chat.currentResourceId])
        }
        title: Design.UiText.get("仅将图片加入会话记录")
        nameFilters: ["图片 (*.png *.jpg *.jpeg *.webp *.gif *.bmp)"]
        onAccepted: {
            if (target === locationKey() && window.controller.projects.writable)
                window.controller.attachImage(selectedFile)
        }
    }
    FolderDialog { id: imageFolder; title: "选择图片序列目录"; onAccepted: window.controller.openImageSequence(selectedFolder) }
    FileDialog {
        id: exportDialog
        property var blockSnapshot: ({})
        title: "导出内容数据"
        fileMode: FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: ["JSON 数据 (*.json)"]
        onAccepted: {
            // 文件选择期间可能撤权。落盘前再次核对，导出内容不包含界面内部的会话与任务标识。
            if (blockSnapshot.blockId && blockWindows.canRead(blockSnapshot)) {
                const data = Object.assign({}, blockSnapshot)
                delete data.threadSession
                delete data.threadArtifact
                window.controller.exportBlock(data, selectedFile)
            }
            blockSnapshot = ({})
        }
        onRejected: blockSnapshot = ({})
    }
    Timer {
        running: exportDialog.visible && (!!exportDialog.blockSnapshot.threadSession || !!exportDialog.blockSnapshot.threadArtifact)
        interval: 2000; repeat: true
        onTriggered: {
            if (blockWindows.canRead(exportDialog.blockSnapshot)) return
            exportDialog.blockSnapshot = ({})
            exportDialog.close()
        }
    }
    MessageDialog { id: exportNotice; title: "内容已导出" }
    Connections {
        target: window.controller
        function onBlockExportRequested(block: var) {
            if (!blockWindows.canRead(block)) return
            exportDialog.blockSnapshot = block
            exportDialog.open()
        }
        function onBlockExported(path: string) { exportNotice.text = path; exportNotice.open() }
    }
    Design.ImagePreview { id: imagePreview; controller: window.controller }
    header: Design.WorkbenchTitleBar {
        id: titleBar
        windowHandle: window
        workspace: workspaceController
        // 切换面板时控制器仍保留原会话，窗口标题不沿用后台会话的名称。
        sessionTitle: "Pini Agent"
        settingsOpen: settingsPage.visible
        notificationsOpen: window.notificationMode && notificationWorkspace.fullPage
        projectHeading: projectWorkbench.headerInWindow ? projectWorkbench.project.title || "" : ""
        workspaceOpen: projectWorkbench.workspaceActive
        onProjectToolsRequested: anchor => projectWorkbench.openProjectTools(anchor)
        onProjectFilesRequested: {
            if (projectWorkbench.workspaceActive) window.dismissFiles()
            else if (window.controller.workspacePath) window.revealFiles()
            else if (window.controller.projects.writable) projectWorkbench.addWorkspace()
        }
        navigationWidth: window.compactRail ? 64 : navSlot.visible ? navSlot.width : 0
        railAtLeft: window.compactRail || (navSlot.visible && navSlot.x < 2 && navSlot.y < 2)
        filesWidth: !dock.customized && fileSlot.visible ? fileSlot.width + dock.splitGap : 0
        // 切页时后台会话可能仍有 ID，只有当前页面所属的会话才显示操作菜单。
        conversationVisible: window.scopedConversation ? window.canShowConversationFiles
            : !!window.controller.currentSessionId || window.controller.previewMode
        arranging: dock.arranging
        onArrangeRequested: { if (dock.arranging) dock.arranging = false; else window.showSettings(1) }
        onMoveRequested: dock.chooseMove()
        onResetRequested: dock.resetLayout()
        onSidebarRequested: window.toggleNavigation()
        onFilesRequested: window.toggleFiles()
        canOpenWorkspace: window.controller.projects.writable && !window.controller.previewMode && !!window.controller.currentProjectId
        onOpenWorkspaceRequested: filePanel.chooseWorkspace()
        onMenuRequested: chatMenu.popup(titleBar, Math.max(0, titleBar.width - filesWidth - 220), titleBar.height)
    }
    Design.LegacyPanelLayout { id: layoutSettings }
    Design.EmptyWorkspacePanelPolicy {
        id: emptyWorkspacePanel
        hasWorkspace: !!workspaceController.rootPath
        customized: dock.customized
        intent: dock.fileVisibilityIntent
    }
    function layoutScope() {
        return controller.previewMode ? "preview" : controller.currentWorkspaceId ? "workspace/" + controller.currentWorkspaceId : "project/" + controller.currentProjectId
    }
    function defaultPanels(reset: bool): var {
        // 首次迁移沿用旧版保存的两侧宽度；之后按工作区保存分支比例。
        const width = Math.max(1050,window.width)
        const nav = Math.min(width*0.40,224)
        const files = Math.min((width-nav)*0.70,reset ? 600 : layoutSettings.previewWidth || 600)
        return {axis:1,fraction:nav/width,a:{tabs:["navigation"],active:"navigation"},
            b:{axis:1,fraction:1-files/(width-nav),a:{tabs:["chat"],active:"chat"},b:{tabs:["files","browser"],active:"files"}}}
    }
    // 文件面板随当前授权会话打开。切换上下文后收回临时展示，不复用上一个工作区。
    property string filesContext: ""
    readonly property bool scopedConversation: requirementMode || teamMode || libraryMode
    readonly property bool canShowConversationFiles: requirementMode ? requirementWorkspace.hasConversation
        : teamMode ? teamWorkbench.hasConversation : libraryMode ? flowLibrary.hasConversation : true
    // 尚未打开当前范围的会话时，不展示上一个会话的忙碌状态。
    // 宽窄导航共享同一只桌面助手，切换布局时保留位置。
    Design.PiniMascot {
        id: desktopPet
        host: window
        agent: window.canShowConversationFiles ? window.controller.agent : null
        delivery: window.requirementMode ? requirementWorkspace.deliverySummary : null
    }
    onCanShowConversationFilesChanged: if (!canShowConversationFiles) filesContext = ""
    function revealFiles() {
        if (notificationMode) notificationMode = false
        if (scopedConversation) {
            if (!canShowConversationFiles) return false
            filesContext = currentContext()
        }
        if (projectWorkbench.visible) {
            projectWorkbench.openWorkspace()
            dock.showPanel("chat")
        } else dock.showPanel("files")
        return true
    }
    // 显式关闭只收起文件区，保留编辑页签与草稿，重复触发也不会反向打开。
    function dismissFiles() {
        if (projectWorkbench.visible && projectWorkbench.workspaceActive) { projectWorkbench.openSection(2); return }
        if (fileSlot.visible) {
            filesContext = ""
            dock.hidePanel("files")
            dock.showPanel("chat")
        }
    }
    function toggleFiles() {
        if ((projectWorkbench.visible && projectWorkbench.workspaceActive) || fileSlot.visible) dismissFiles()
        else revealFiles()
    }
    function saveWindowLayout() {
        dock.store()
        consoleWindow.saveLayout()
    }
    Connections {
        target: Qt.application
        function onAboutToQuit() { if (window.visible) window.saveWindowLayout() }
    }
    onClosing: event => {
        // 工作区内流程草稿与源码修改分别确认，取消任一项都不能退出应用。
        if (!projectWorkbench.canNavigate(function(){ window.close(); })) {
            event.accepted = false;
            return;
        }
        if (!window.editorCloseApproved && workspaceController.hasUnsaved) {
            event.accepted=false; editorExit.open(); return
        }
        saveWindowLayout()
        desktopPet.putAway()
        consoleWindow.hide()
    }
    Design.WorkbenchConfirmDialog {
        id: editorExit
        title: Design.UiText.get("退出前保存修改？")
        message: "可将修改保存到原文件，或保留恢复草稿以便下次继续。"
        detail: workspaceController.error
        detailIsError: !!detail
        primaryText: "保存并退出"
        secondaryText: "保留草稿退出"
        onPrimaryRequested: {
            if (workspaceController.saveAll()) {
                workspaceController.approveExit(); window.editorCloseApproved=true
                close(); window.close()
            }
        }
        onSecondaryRequested: {
            if (workspaceController.flushDrafts()) {
                workspaceController.approveExit(); window.editorCloseApproved=true
                close(); window.close()
            }
        }
    }
    Component.onCompleted: {
        layoutSettings.load()
        layoutReady = true
        dock.restore(layoutScope())
        Qt.callLater(() => consoleWindow.restoreWindow())
        Qt.callLater(window.restoreProjectConversation)
        controller.setDarkTheme(Design.Theme.dark)
        workspaceController.bindFolder(controller.workspacePath, controller.previewMode)
    }

    Shortcut { sequences: [StandardKey.New]; enabled: window.controller.projects.writable; onActivated: sidebar.createProject() }
    Shortcut { sequences: [StandardKey.Copy]; enabled: SelectionCoordinator.hasSelection; onActivated: SelectionCoordinator.copy() }
    Shortcut { sequence: "Ctrl+B"; onActivated: window.toggleNavigation() }
    Shortcut {
        sequence: "Ctrl+K"
        onActivated: { if (window.compactWindow) window.navigationExpanded = true; dock.showPanel("navigation"); sidebar.showSearch() }
    }
    // 主窗口只保留一个粒子场，跨导航、内容和设置连续运动。壁纸图片仍限原页面。
    Design.WallpaperSurface {
        anchors.fill: parent
        z: 60
        particlesOnly: true
        chat: !settingsPage.visible && (window.requirementMode || !!window.controller.currentSessionId)
        opacity: 0.36
    }
    RowLayout {
        visible: !settingsPage.visible
        anchors.fill: parent
        anchors.topMargin: titleBar.height
        spacing: 0
        Design.CompactNavigation {
            mascot: desktopPet
            visible: window.compactRail
            onTeamRequested: anchor => teamNavigationMenu.present(anchor)
            onTemplatesRequested: window.showWorkflowLibrary()
            onConnectionsRequested: anchor => connectionsMenu.popup(anchor, anchor.width + 6, 0)
            Layout.preferredWidth: 64
            Layout.fillHeight: true
            unread: navigation.unread
            onExpandRequested: window.toggleNavigation()
            onSearchRequested: navigation.begin(false)
            onInboxRequested: navigation.showInbox()
            onPluginsRequested: window.togglePluginLibrary()
            onSettingsRequested: window.showSettings(0)
        }
        Design.DockSurface {
            id: dock
            defaultRail: 224
            Layout.fillWidth: true; Layout.fillHeight: true
            titles: ({"navigation":"项目","chat":Design.UiText.get("项目工作台"),"files":"文件","browser":Design.UiText.get("工作区浏览器")})
            minimumSizes: ({"navigation":[200,120],"chat":[360,240],"files":[260,160],"browser":[290,160]})
            optionalTabs: ({"browser":"files"})
            initialHidden: ["browser"].concat(layoutSettings.sidebarShown ? [] : ["navigation"]).concat(layoutSettings.filesShown ? [] : ["files"])
            // 空目录的上下文策略与窄窗口策略合并，不覆盖已保存的面板树和显式预设。
            suppressed: {
                // 主会话优先占用自动布局。用户主动打开文件、浏览器或自定义停靠后沿用原布局。
                const hideTools = window.notificationMode || (window.scopedConversation &&
                    (!window.canShowConversationFiles || window.filesContext !== window.currentContext())) ||
                    // 停靠区域的显隐由会话状态决定，不能反向依赖面板布局后的可见性。
                    (!window.scopedConversation && !window.controller.currentSessionId && !window.controller.previewMode) ||
                    emptyWorkspacePanel.suppressed ||
                    (!customized && emptyWorkspacePanel.intent !== 1 &&
                     (window.width < 1100 || (!!window.controller.currentSessionId && dock.hidden.includes("browser"))))
                return (window.compactRail ? ["navigation"] : []).concat(hideTools ? ["files", "browser"] : [])
            }
            makeDefault: window.defaultPanels
            Design.DockPanel {
                id: navSlot; host: dock; panelId: "navigation"
                Design.Sidebar {
                    mascot: desktopPet
                    id: sidebar; anchors.fill: parent
                    beforeNavigate:action=>projectWorkbench.canNavigate(action)
                    activeSection: connectionsMenu.visible ? 3 : window.notificationMode ? 4 : window.libraryMode ? 2 : window.teamMode ? 1 : 0
                    pendingCount: workspaceActivity.pendingCount
                    unread: navigation.unread
                    onContextRequested: (project, workspace) => window.enterProject(project, workspace)
                    selectedStep: transcriptContainer.acceptance.kind === 2 ? transcriptContainer.acceptance.task || "" : sessionContext.task.id || ""
                    onHomeRequested: project => window.showRequirementConversation(project, "", true)
                    onStepRequested: (project, workflow, task, acceptance) => navigate(() => {
                        if (project !== window.controller.currentProjectId) return
                        // 验收必须回到原人工请求。权限失效时不降级为普通员工会话。
                        const runtime = window.controller.teamRuntime
                        const request = acceptance ? runtime.humanParticipation(task) : {}
                        if (request.error) { navigationError = request.error; return }
                        const target = request.id ? window.openRelatedParticipation(task)
                                                  : TaskNavigation.resolve(runtime, project, workflow, task)
                        navigationError = target.error || (target.session ? "" : "原会话当前不可用")
                        if (!navigationError && !request.id) {
                            // 重复点击正在阅读的任务时保留当前位置；通知和文档中的显式定位仍然生效。
                            if (!acceptance && transcript.visible && !window.notificationMode
                                    && !window.controller.previewMode && !sessionReading.reading
                                    && target.session === window.controller.currentSessionId
                                    && target.task && target.task === sessionContext.selectedTaskId
                                    && target.task === sessionContext.task.id) return
                            window.openRelatedConversation(target.session, target.task, target.anchor)
                        }
                    })
                    onSessionRequested: session => window.selectSessionSafely(session)
                    onChatCreated: window.revealConversation()
                    onJumpRequested: navigation.begin(false)
                    onTeamRequested: anchor => teamNavigationMenu.present(anchor)
                    onTemplatesRequested: window.showWorkflowLibrary()
                    onConnectionsRequested: anchor => connectionsMenu.popup(anchor, anchor.width + 6, 0)
                    onWorkspaceRequested: anchor => workspaceMenu.popup(anchor, anchor.width + 6, 0)
                    onPluginsRequested: window.togglePluginLibrary()
                    onOverviewRequested: window.showProject(window.controller.currentProjectId, window.controller.currentWorkspaceId)
                    onSettingsRequested: anchor => window.showSettings(0)
                    onInboxRequested: navigation.showInbox()
                    workflowSelection: projectWorkbench.selectedWorkflow
                    requirementSelection: window.requirementMode ? requirementWorkspace.requirementId : projectWorkbench.selectedRequirement
                    inRequirement: window.requirementMode
                    threadWorkspace: requirementWorkspace
                    threadTask: requirementWorkspace.followThread ? origin.thread?.threadTask || "" : ""
                    onThreadHomeRequested: progress => {
                        if (!window.requirementMode) window.returnFromSession()
                        if (window.requirementMode) requirementWorkspace.showThreadHome(progress)
                    }
                    onRequirementRequested: (project, requirement) => window.openProjectRequirement(project, requirement)
                    onWorkflowRequested: (project, workflow, workspace) => window.openProjectExecution(project, workflow, workspace)
                    sleepingWorkspaces: consoleWindow.sleepingWorkspaces
                    controller: window.controller
                    onCollapseRequested: window.toggleNavigation()
                }
            }
            Design.DockPanel {
                host: dock; panelId: "chat"
        Design.WorkflowLibrary {
            id: flowLibrary
            transform: Design.EntranceMotion { id: flowLibraryMotion; targetItem: flowLibrary; stationary: true }
            opacity: flowLibraryMotion.contentOpacity
            onSessionRequested: session => window.selectSessionSafely(session)
            onOriginalTaskOpened: task => {
                window.revealConversation()
                sessionReading.closeReader(false)
                sessionContext.selectTask(task)
            }
            notificationsOpen: window.notificationMode
            onTeamSetupRequested: teamWorkspace.begin("")
            onNewProjectRequested: draft => sidebar.createProject(project => {
                flowLibrary.receiveProject(project, draft)
                return true
            })
            onWorkspaceRequested:window.toggleFiles()
            visible:window.libraryMode && !(window.notificationMode && notificationWorkspace.fullPage)
            anchors.fill:parent
            anchors.rightMargin: visible ? notificationWorkspace.inset : 0
            controller:window.controller
            onDesignRequested:(project,version)=>window.openLibraryFlow(project,0,version,"")
            onRunRequested: (project,run) => {
                // 仅当前需求版本返回主会话；历史版本与独立运行仍定位原批次。
                const snapshot = controller.teamRuntime.workflowGraphRunDetails(run).graph
                const demand = (controller.teamRuntime.data.requirements || []).find(r =>
                    r.project === project && r.id === snapshot?.requirementId)
                if (demand && demand.versions.length === snapshot.requirementVersion &&
                        controller.teamRuntime.conversationDelivery(project,demand.id,snapshot.requirementVersion).id === run)
                    window.showRequirementConversation(project,demand.id,true)
                else window.openLibraryFlow(project,1,0,run)
            }
            onFileRequested:path=>{if (window.revealFiles()) workspaceController.open(path)}
            onImageRequested:image=>imagePreview.openImage(image)
            onApprovalRequested:agentApproval.present(window.controller.agent.approval.token)
        }
        Design.RequirementConversationWorkspace {
            id: requirementWorkspace
            onGlassSettingsRequested: window.showSettings(0)
            onGlassPluginsRequested: window.togglePluginLibrary()
            onGlassCreateRequested: sidebar.createProject()
            transform: Design.EntranceMotion { id: requirementWorkspaceMotion; targetItem: requirementWorkspace; stationary: true }
            opacity: requirementWorkspaceMotion.contentOpacity
            notificationsOpen: window.notificationMode
            openParticipation: (task,preview) => window.openRelatedParticipation(task,preview)
            pageActive: window.requirementMode
            // 员工子会话保留当前需求的来路。项目、会话或具体任务改变后不沿用原侧栏。
            followThread: (!window.requirementMode || !!origin.movingThread) && !window.teamMode && !window.libraryMode &&
                !!origin.thread?.threadTask && origin.thread.project === controller.currentProjectId &&
                origin.thread.requirement === requirementId && origin.thread.project === projectId &&
                origin.thread.threadRevision === version.revision &&
                !window.controller.previewMode
            visible: pageActive && !(window.notificationMode && notificationWorkspace.fullPage)
            anchors.fill:parent
            anchors.rightMargin: visible ? notificationWorkspace.inset : 0
            controller:window.controller
            onResultsRequested: {
                window.showProject(requirementWorkspace.projectId, "")
                projectWorkbench.openSection(2)
            }
            onBackRequested:window.showProject(requirementWorkspace.projectId, "")
            // 从动态打开的需求保留项目主会话来路，历史索引打开的需求仍返回索引。
            onActivityRequested: id => window.showRequirementConversation(requirementWorkspace.projectId, id, false, true)
            onProjectHomeRequested: window.showRequirementConversation(requirementWorkspace.projectId, "", true)
            onRequirementRequested: id => window.showRequirementConversation(requirementWorkspace.projectId, id)
            // 缺少员工时原地配置，关闭后仍由需求会话按原项目刷新授权。
            onTeamRequested: teamWorkspace.begin("")
            onTemplatesRequested: window.showWorkflowLibrary()
            // 审批会话已由插件打开，同步切换后只补返回来源，不能再次选择会话。
            onDecisionOpened: (session,project,requirement,browsing) => {
                if (session === window.controller.currentSessionId)
                    origin.remember({project,requirement,browsing}, session)
            }
            onDetailsRequested:(project,requirement)=>{window.showProject(project, "");projectWorkbench.openRequirement(requirement)}
            onConversationRequested: (session, task, anchor) => window.openRelatedConversation(session, task, anchor)
            onWorkspaceRequested:window.toggleFiles()
            onFileRequested:path=>{if (window.revealFiles()) workspaceController.open(path)}
            onImageRequested:image=>imagePreview.openImage(image)
            onApprovalRequested:agentApproval.present(window.controller.agent.approval.token)
        }
        Design.NotificationWorkspace {
            id: notificationWorkspace
            transform: Design.EntranceMotion { targetItem: notificationWorkspace; horizontal: true }
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.right: parent.right
            visible:window.notificationMode
            terminalRows: consoleWindow.activityRows
            controller:window.controller;center:navigation.notificationCenter
            failure:navigation.notificationError
            onBackRequested:window.notificationMode=false
            onVisit:entry=>navigation.choose(entry,null,true)
        }
        Design.EmployeeWorkbench {
            id: teamWorkbench
            transform: Design.EntranceMotion { id: teamWorkbenchMotion; targetItem: teamWorkbench; stationary: true }
            opacity: teamWorkbenchMotion.contentOpacity
            notificationsOpen: window.notificationMode
            narrowWindow: window.width < 1132
            onLinkedProjectRequested: project => window.enterProject(project, "")
            visible: window.teamMode && !window.libraryMode && !(window.notificationMode && notificationWorkspace.fullPage)
            anchors.fill: parent
            anchors.rightMargin: visible ? notificationWorkspace.inset : 0
            controller: window.controller
            notificationCenter:navigation.notificationCenter
            onNotificationRequested:entry=>navigation.choose(entry,null,true)
            onConfigurationRequested: team => teamWorkspace.begin(team)
            onExecutionRequested: { teamWorkspace.refresh(); teamRun.open() }
            onAgentsRequested: anchor => agentCenterMenu.popup(anchor, 0, anchor.height)
            onBotsRequested: botDialog.begin()
            onSupervisionRequested: supervisionDialog.begin()
            onTaskLocated: (task, anchor) => { if (anchor) transcript.seekMessage(anchor, task) }
            onProjectRequested: project => {
                const from = {member: teamWorkbench.memberId, name: teamWorkbench.employee.name || "",
                              filter: teamWorkbench.projectId, team: teamWorkbench.teamId}
                window.revealConversation()
                if (from.member) origin.remember(from)
                if (teamWorkbench.workMode === 1 && teamWorkbench.taskId) {
                    sessionReading.closeReader(false)
                    sessionContext.selectTask(teamWorkbench.taskId)
                }
            }
            onProjectTaskRequested:(project,workflow,task)=>{window.showProject(project,"");projectWorkbench.inspectEmployeeTask(workflow,task)}
            onFileRequested:path=>{if (window.revealFiles()) workspaceController.open(path)}
            onImageRequested:image=>imagePreview.openImage(image)
            onApprovalRequested:agentApproval.present(window.controller.agent.approval.token)
            onWorkspaceRequested:window.toggleFiles()
        }
                ColumnLayout {
                    id: sessionColumn
                    // 验收报告属于原会话。通知覆盖时冻结交互，保留阅读器和权限轮询。
                    readonly property bool covered: window.notificationMode && notificationWorkspace.fullPage
                    visible: !window.changingPage && !window.requirementMode && !window.teamMode && !window.libraryMode
                    enabled: !covered
                    opacity: covered ? 0 : 1
                    onCoveredChanged: if (!covered && visible && sessionReading) sessionReading.checkAccess()
                    anchors.fill: parent
                    anchors.rightMargin: visible ? notificationWorkspace.inset : 0
                    spacing: 0
                    Design.ConversationPageHeader {
                        visible: !!window.controller.currentSessionId && !window.controller.previewMode
                        Layout.fillWidth: true
                        title: threadAccess.blocked ? Design.UiText.get("员工会话暂不可读") : sessionContext.heading
                        linked: origin.available
                        subtitle: origin.available ? origin.label : window.controller.projectName
                        backLabel: origin.label
                        contextLabel: Design.UiText.get(transcriptContainer.showImpact ? "执行影响" : "关联会话")
                        workspaceEnabled: !threadAccess.blocked
                        contextEnabled: !threadAccess.blocked && transcriptContainer.contextEnabled
                        contextVisible: transcriptContainer.contextVisible
                        onBackRequested: window.returnFromSession()
                        onWorkspaceRequested: window.toggleFiles()
                        onContextRequested: transcriptContainer.toggle()
                    }
                    Design.ThreadAccessNotice {
                        id: threadAccess
                        controller: window.controller
                        active: sessionColumn.visible
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        onBlockedChanged: {
                            if (!blocked || !transcript) return
                            // 撤权时同时收回仍可复制的选区和当前线程的预览，保留返回来路。
                            transcript.cancelJump()
                            transcript.selectionManager.finish()
                            transcript.selectionDocument.clearSelection()
                            if (imagePreview.opened) imagePreview.close()
                        }
                    }
                    Design.MessageReadingArea {
                        id: sessionReading
                        visible: !threadAccess.blocked
                        enabled: visible
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        links: transcript.documentLinks
                        onReferenceAdded: session => {
                            transcriptContainer.replyFocusSession = session
                            Qt.callLater(transcriptContainer.focusPreparedComment)
                        }
                    Design.ConversationSplitView {
                        id: transcriptContainer
                        property string replyFocusSession: ""
                        function prepareReply(session) {
                            replyFocusSession = session
                            if (compact && narrowOpen) closeContext()
                            else Qt.callLater(focusPreparedComment)
                        }
                        function focusPreparedComment() {
                            const session = replyFocusSession
                            replyFocusSession = ""
                            if (!session || session !== window.controller.currentSessionId || !sessionColumn.visible) return
                            composer.input.cursorPosition = composer.input.length
                            composer.input.forceActiveFocus()
                        }
                        onContextClosed: focusPreparedComment()
                        readonly property var acceptance: transcript.participation
                        readonly property bool showImpact: !!acceptance.id && (acceptance.kind !== 2 || acceptance.state === 4)
                        contextEnabled: !window.notificationMode && (showImpact || sessionContext.available) && !sessionReading.reading
                        anchors.fill: parent
                        contextContent: Pane {
                            anchors.fill: parent; padding: 16
                            background: Rectangle {color: Design.Theme.sidebar}
                            contentItem: ScrollView {
                                id: relatedScroll; clip: true; contentWidth: availableWidth
                                ColumnLayout {
                                    width: relatedScroll.availableWidth; spacing: 16
                                    Design.ConversationContextHeading {Layout.fillWidth:true;title:Design.UiText.get(transcriptContainer.showImpact ? "执行影响" : "关联会话");onCloseRequested:transcriptContainer.closeContext()}
                                    Design.ParticipationImpact {
                                        Layout.fillWidth: true
                                        visible: transcriptContainer.showImpact
                                        request: transcriptContainer.acceptance
                                    }
                                    Design.SessionConversationContext {
                                        id: sessionContext
                                        openParticipation: task => window.openRelatedParticipation(task)
                                        visible: available
                                        Layout.fillWidth: true
                                        active: sessionReading.visible
                                        controller: window.controller
                                        request: transcriptContainer.acceptance
                                        onReportRequested: transcript.documentLinks.showAcceptance(transcriptContainer.acceptance, false)
                                        onRequirementRequested: (project,requirement) => window.showRequirementConversation(project,requirement)
                                        onConversationRequested: (session, task, anchor) => window.openRelatedConversation(session, task, anchor)
                                        onCommentPrepared: {
                                            transcriptContainer.replyFocusSession = window.controller.currentSessionId
                                            // 等窄窗抽屉关闭后再定位草稿，避免弹层还原焦点盖过输入框；宽屏保留停靠偏好。
                                            if (transcriptContainer.compact && transcriptContainer.narrowOpen) transcriptContainer.closeContext()
                                            else Qt.callLater(transcriptContainer.focusPreparedComment)
                                        }
                                    }
                                }
                            }
                        }
                        ColumnLayout {
                            anchors.fill: parent; spacing: 0
                            Design.BotSessionBar { Layout.fillWidth: true; controller: window.controller; onManageRequested: botDialog.begin() }
                            Rectangle {
                                visible: window.controller.errorMessage.length > 0
                                Layout.fillWidth: true
                                implicitHeight: errorRow.implicitHeight + 16
                                color: Design.Theme.surface
                                RowLayout {
                                    id: errorRow
                                    anchors.fill: parent
                                    anchors.margins: 8
                                    Text { text: window.controller.errorMessage; wrapMode: Text.Wrap; Layout.fillWidth: true; color: Design.Theme.warning; font.pixelSize: Design.Theme.captionSize }
                                    Design.IconButton { iconName: "close"; tooltip: "关闭提示"; onClicked: window.controller.clearError() }
                                }
                            }
                            Item {
                                id: transcriptArea
                                // 会话与滚动锚点一起切换，避免正文随侧栏重复闪淡。
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Design.WallpaperSurface {
                                    drawParticles: false
                                    anchors.fill: parent
                                    chat: true
                                    visible: !settingsPage.visible && transcript.visible
                                }
                                Design.EmptyState {
                                    anchors.fill: parent
                                    visible: (!!window.controller.currentSessionId || window.controller.previewMode) && window.controller.messages.count === 0 && !transcriptContainer.acceptance.id
                                    onPromptSelected: (prompt) => composer.setPrompt(prompt)
                                    onPreviewRequested: window.controller.showPreview()
                                }
                                Design.ChatScrollView {
                                    id: transcript
                                    // 通知覆盖及同会话切页保留阅读位置。隐藏期间切换到其他会话时，
                                    // 只让目标页创建消息行，避免主列表重复解析同一份正文和配置卡。
                                    property string retainedSession: ""
                                    readonly property bool attached: sessionColumn.visible || window.controller.previewMode ||
                                        (!!retainedSession && retainedSession === window.controller.currentSessionId)
                                    model: attached ? window.controller.messages : null
                                    onAttachedChanged: if (!attached) {
                                        cancelJump()
                                        selectionManager.finish()
                                        sessionPositioned = false
                                    }
                                    onVisibleChanged: {
                                        if (!visible) retainedSession = window.controller.currentSessionId
                                        else Qt.callLater(restoreAttached)
                                    }
                                    function restoreAttached() {
                                        if (visible && !sessionPositioned && !jumpMessageId) resetForSession()
                                    }
                                    // 从全局通知回到原聊天时也保留真实员工身份；不借用后来切换的任职。
                                    speakerName: {
                                        const session = window.controller.currentSessionId
                                        // 员工身份随会话和授权刷新，避免为修订号跨进程读取整个目录。
                                        const revision = transcript.accessVersion
                                        if (!transcript.visible || !session || !window.controller.teamRuntime) return ""
                                        const owners = window.controller.teamRuntime.employeeInboxContexts([{session:session}])
                                        return owners[session]?.name || ""
                                    }
                                    showAcceptanceContext:false
                                    onParticipationPrepared: session => transcriptContainer.prepareReply(session)
                                    onDeliveryRequested: workflow => sessionContext.openConversation(workflow, "")
                                    visible: !!window.controller.currentSessionId || window.controller.previewMode
                                    anchors.fill: parent
                                    controller: window.controller
                                    onFileRequested: (path) => { window.revealFiles(); workspaceController.open(path) }
                                    onImageRequested: (image) => imagePreview.openImage(image)
                                }
                                Design.ProjectWorkbench {
                                    id: projectWorkbench
                                    headerInWindow: visible && !gallery && !group && !taskActive && !nodeActive
                                        && !!project.title && !dock.arranging
                                        && !window.scopedConversation && !titleBar.notificationsOpen && !settingsPage.visible
                                    // 工作区数据可能在窗口创建后才就绪。只接管普通项目的默认落点，保留显式历史和详情。
                                    readonly property bool defaultLanding: visible && !indexRequested && showRequirements
                                        && !showDeliverables && !taskActive && !workspaceActive && !nodeActive
                                        && window.canEnterConversation(window.controller.currentProjectId)
                                    onDefaultLandingChanged: if (defaultLanding && window.layoutReady) Qt.callLater(window.restoreProjectConversation)
                                    onProjectChatRequested: {
                                        const project = window.controller.currentProjectId
                                        if (window.canEnterConversation(project))
                                            window.showRequirementConversation(project, requirementWorkspace.resumeTarget(project), true)
                                        else openSection(0)
                                    }
                                    transform: Design.EntranceMotion { targetItem: projectWorkbench }
                                    onDeliveryOpened: (project,requirement) => window.showRequirementConversation(project,requirement,true)
                                    onStartRequested: draft => sidebar.createProject(project => {
                                        // 新建成功才交接，取消或失败保留原文，绝不自动发给模型。
                                        if (requirementWorkspace.keepProjectDraft(project, draft))
                                            projectWorkbench.clearStart(draft)
                                    }, draft.trim().split(/[，。！？；\n]/)[0].replace(/^(请|帮我|制作|做一个|开发|离线|\s|PC)+/i,"").slice(0,24))
                                    onProjectRequested: project => window.enterProject(project, "")
                                    anchors.fill: parent
                                    visible: !window.controller.currentSessionId && !window.controller.previewMode
                                    controller: window.controller
                                    onOverviewRequested: {
                                        window.showWorkflowLibrary()
                                        if (window.libraryMode) flowLibrary.openOverview()
                                    }
                                    onRequirementConversationRequested:requirement=>window.showRequirementConversation(window.controller.currentProjectId,requirement)
                                    onFilesRequested: window.revealFiles()
                                    onNewProjectRequested: sidebar.createProject()
                                    onTeamRequested: projectOnly => window.showTeams(projectOnly)
                                    onEmployeeRequested:(member,project,task)=>{window.showTeams(false);teamWorkbench.openEmployee(member,project,task)}
                                }
                                Design.ChatOverview {
                                    // 一屏能看完且没有更早消息时，无需在左侧显示零散的定位刻度。
                                    visible: (!!window.controller.currentSessionId || window.controller.previewMode)
                                        && (transcript.contentHeight > transcript.height || window.controller.messages.hasOlder)
                                        && (transcriptContainer.acceptance.kind !== 2 || messageCount > 1)
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    anchors.topMargin: 18
                                    anchors.bottomMargin: 18
                                    view: transcript
                                    messageCount: window.controller.messages.totalCount
                                    loadedCount: window.controller.messages.count
                                    currentFraction: {
                                        const row = Math.max(0, transcript.indexAt(transcript.width / 2, transcript.contentY + 2))
                                        return (messageCount - loadedCount + row) / Math.max(1, messageCount - 1)
                                    }
                                    onSeekRequested: (fraction) => transcript.seekFraction(fraction)
                                }
                            }
                            // 为历史定位预留固定高度，按钮显隐不会覆盖文字或改变列表视口。
                            Item {
                                Layout.fillWidth: true
                                implicitHeight: window.controller.messages.count > 0 ? 36 : 0
                                Design.IconButton {
                                    anchors.centerIn: parent
                                    visible: transcript.visible && !transcript.followingEnd && !transcript.atYEnd
                                    iconName: "down"
                                    tooltip: "回到最新消息"
                                    background: Rectangle { radius: 16; color: Design.Theme.surface; border.color: Design.Theme.border }
                                    onClicked: transcript.revealLatest()
                                }
                            }
                            Item {
                                visible: window.controller.activityStatus === 1
                                Layout.fillWidth: true
                                implicitHeight: 40
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: 36; height: 32; radius: 16
                                    color: Design.Theme.background; border.color: Design.Theme.border
                                    Design.Icon { anchors.centerIn: parent; name: "dots"; width: 20; height: 20; color: Design.Theme.muted }
                                    Accessible.name: "正在处理"
                                }
                            }
                            Design.ChangesSummary {
                                visible: Number(window.controller.changeSummary.fileCount || 0) > 0
                                Layout.fillWidth: true
                                summary: window.controller.changeSummary
                                onFileRequested: (path) => { window.revealFiles(); workspaceController.open(path) }
                            }
                            Design.Composer {
                                visible: !!window.controller.currentSessionId || window.controller.previewMode
                                onApprovalRequested: agentApproval.present(window.controller.agent.approval.token || "")
                                id: composer
                                readonly property bool inAcceptance: transcriptContainer.acceptance.kind === 2
                                participationContext: transcriptContainer.acceptance
                                textSendButton: true
                                showEngine: !transcriptContainer.acceptance.id
                                conversationHint: participation.unavailable ? Design.UiText.get("参与事项暂不可读，请核对访问权限。")
                                    : participation.expired ? Design.UiText.get("请取消标记后继续普通讨论")
                                    : !participation.request ? "" : Design.UiText.get(inAcceptance ? "输入验收意见" : "直接聊天表达意见，或补充信息…")
                                Layout.fillWidth: true
                                Layout.maximumWidth: Math.min(parent.width - 48, Design.ChatPreferences.textWidth)
                                Layout.alignment: Qt.AlignHCenter
                                Layout.bottomMargin: 15
                                Layout.topMargin: 8
                                controller: window.controller
                                onSubmitted: transcript.revealLatest()
                            }
                        }
                    }
                    }
                }
            }
            Design.DockPanel {
                host: dock; panelId: "browser"
                Design.WorkspaceBrowser {
                    id: browserPane
                    anchors.fill: parent
                    workspaceId: window.controller.currentWorkspaceId
                    sessionId: window.controller.currentSessionId
                    onElementPicked: (session,details,image) => {
                        if (session !== window.controller.currentSessionId) return
                        window.controller.captureDesignElement(session,details,image)
                        window.revealConversation()
                        composer.input.forceActiveFocus()
                    }
                    writable: window.controller.projects.writable
                }
            }
            Design.DockPanel {
                id: fileSlot; host: dock; panelId: "files"
                ColumnLayout {
                    parent:projectWorkbench.visible && projectWorkbench.workspaceActive ? projectWorkbench.workspaceHost : fileSlot
                    anchors.fill: parent; spacing: 0
                    Design.WorkspaceTabs {
                        visible: dock.customized && workspaceController.tabs.length > 0
                        Layout.fillWidth: true; Layout.preferredHeight: 32
                        workspace: workspaceController
                    }
                    Design.FilePanel {
                        id: filePanel
                        onCloseRequested: window.dismissFiles()
                        Layout.fillWidth: true; Layout.fillHeight: true
                        workspace: workspaceController; controller: window.controller
                    }
                }
            }
        }
        Loader {
            active: window.previewDockOpen
            visible: active
            Layout.fillHeight: true
            Layout.preferredWidth: Math.min(528, Math.max(410, window.width - 830))
            Layout.minimumWidth: 400
            sourceComponent: Design.PluginPreviewDock {
                service: window.controller.plugins
                onDismissed: window.previewDockOpen = false
                onManageRequested: window.showSettings(6)
            }
        }
    }
    Connections {
        target: Design.Theme
        function onDarkChanged() { window.controller.setDarkTheme(Design.Theme.dark); window.update() }
    }
    Connections {
        target: window.controller
        function onWorkspaceChanged() {
            window.leaveTeamsOnContextChange()
            if (window.layoutReady) dock.restore(window.layoutScope())
            workspaceController.bindFolder(window.controller.workspacePath, window.controller.previewMode)
        }
        function onSessionChanged() {
            window.leaveTeamsOnContextChange()
            // 定位任务属于原会话，切换后不能继续加载另一段历史。
            if (transcript.attached)
                transcript.resetForSession(!!window.locatingSession && window.locatingSession === window.controller.currentSessionId)
        }
    }
}
