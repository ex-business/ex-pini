pragma ComponentBehavior: Bound
import QtQuick
import "WorkflowGraph.js" as Graph
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import ExAgent.Chat
import ExAgent.App as Design

// 项目页优先展示仓库与工作目录；会话按需展开，不隐式创建或运行任务。
ScrollView {
    id: root
    background: Item {
        Loader { anchors.fill: parent; active: root.visible && root.gallery; sourceComponent: Design.GlassBackdrop {} }
        Design.WallpaperSurface { anchors.fill: parent; drawParticles: false; visible: root.gallery && !!sourceData }
    }
    required property QtObject controller
    signal startRequested(string draft)
    signal deliveryOpened(string project, string requirement)
    signal projectRequested(string project)
    function clearStart(sent) { if (start.draft === sent) start.save("new-project", "") }
    signal requirementConversationRequested(string requirement)
    signal employeeRequested(string member,string project,string task)
    function inspectEmployeeTask(workflow, task) { openExecution(workflow, task) }
    property var pendingStage: null
    property string pendingStageContext: ""
    property real pendingStageY: -1
    property real pendingStageExtent: -1
    property int stageLayoutAttempts: 0
    function revealStage(target) {
        pendingStage = target
        pendingStageContext = target ? target.contextKey : ""
        pendingStageY = -1
        pendingStageExtent = -1
        stageLayoutAttempts = 0
        stageDeadline.restart()
        stageLocation.restart()
    }
    Timer {
        id: stageLocation
        interval: 16
        onTriggered: root.settleStageLocation()
    }
    Timer { id: stageDeadline; interval: 1500; onTriggered: { stageLocation.stop(); root.pendingStage = null } }
    Connections {
        target: root.pendingStage
        function onNavigationReadyChanged() { if (root.pendingStage?.navigationReady) stageLocation.restart() }
    }
    Connections {
        target: root.contentItem as Flickable
        function onMovementStarted() { stageLocation.stop(); stageDeadline.stop(); root.pendingStage = null }
    }
    function settleStageLocation() {
        // 后台 Markdown 准备就绪后再等布局稳定；用户滚动、切换或超时即放弃定位。
        const target = pendingStage
        const viewport = root.contentItem as Flickable
        if (!root.visible || !target || !target.visible || !viewport || target.contextKey !== pendingStageContext) { pendingStage = null; return }
        if (!target.navigationReady) return
        const y = target.mapToItem(viewport.contentItem, 0, 0).y
        const extent = Math.max(0, viewport.contentHeight - viewport.height)
        if (++stageLayoutAttempts < 6 && (stageLayoutAttempts < 2 || Math.abs(y - pendingStageY) > 0.5 || Math.abs(extent - pendingStageExtent) > 0.5)) {
            pendingStageY = y
            pendingStageExtent = extent
            stageLocation.restart()
            return
        }
        pendingStage = null
        stageDeadline.stop()
        viewport.cancelFlick()
        viewport.contentY = Math.max(0, Math.min(y - 16,
            viewport.contentHeight - viewport.height))
        target.forceActiveFocus()
    }
    function canNavigate(action) {
        if (!workflowDesigner.visible && !(workflowDesigner.projectId && workflowDesigner.dirty)) return true;
        workflowDesigner.requestLeave(action);
        return false;
    }
    property var selectedRelease: ({})
    function openNode(release, record) {
        selectedRelease = controller.teamRuntime.projectVersionBoard(controller.currentProjectId).find(v => v.id === release) || ({});
        selectedNode = ({release:release,id:record.id,phase:record.phase,title:record.title});
    }
    function resumeDelivery(run,requirement) {
        const runtime = controller.teamRuntime
        const project = controller.currentProjectId
        // 图可能复用需求元数据。点击时只校验这一批次的真实归属，不能串到其他交付。
        const demand = (runtime.data.requirements || []).find(r => r.project === project && r.id === requirement)
        const revision = demand?.versions?.length || 0
        if (revision && run && runtime.conversationDelivery(project,requirement,revision).id === run)
            requirementConversationRequested(requirement)
        else openSection(2)
    }
    function openDelivery() {
        if (!canNavigate(function() { root.openDelivery() })) return
        const project = controller.currentProjectId
        const data = controller.teamRuntime.data
        const runs = controller.teamRuntime.workflowGraphRuns(project)
        const targets = Graph.deliveryTargets(runs)
        const dispatched = new Map(runs.map(r => [r.id, r.dispatchedTasks]))
        // 直接续接最近交付的原会话，不复制消息、不重新派发任务。
        let latest = null
        for (const task of data.tasks || []) {
            if (task.project !== project || task.state !== 4 || !task.result || !targets.has(task.workflow) || !dispatched.get(task.workflow)?.includes(task.id)) continue
            if (!latest || task.updatedAt > latest.updatedAt) latest = task
        }
        if (latest) resumeDelivery(latest.workflow, targets.get(latest.workflow))
        else openSection(2)
    }
    signal projectChatRequested()
    // 历史索引仅从显式入口打开，流程和成果返回需求时恢复原会话。
    property bool indexRequested: false
    function openSection(section) {
        if (!canNavigate(function() { root.openSection(section); })) return;
        workspaceActive = false;
        selectedNode = ({});
        taskPane.selectedWorkflow = "";
        taskPane.selectedRequirement = "";
        indexRequested = false
        showRequirements = section === 0;
        showDeliverables = section === 2;
    }
    function showOverview() {
        if (!canNavigate(function() { root.showOverview(); })) return;
        workspaceActive = false;
        selectedNode = ({});
        showDeliverables = false;
        showRequirements = true;
        taskPane.selectedWorkflow = "";
        taskPane.selectedRequirement = "";
    }
    function openRequirement(requirement, revision) {
        if (!canNavigate(function() { root.openRequirement(requirement, revision); })) return;
        workspaceActive = false;
        selectedNode = ({});
        showDeliverables = false;
        showRequirements = true;
        taskPane.selectedWorkflow = "";
        taskPane.selectedRequirement = requirement;
        if (revision !== undefined) taskPane.selectedRequirementRevision = revision;
    }
    function openExecution(workflow, task) {
        const generic=controller.teamRuntime.workflowGraphRunDetails(workflow);
        if(generic.id && generic.project===controller.currentProjectId){
            if(!canNavigate(function(){root.openExecution(workflow,task)}))return;
            openDesigner(1,0,workflow);
            if(task)workflowDesigner.inspectTask(task);
            return;
        }
        if (!canNavigate(function() { root.openExecution(workflow, task); })) return;
        workspaceActive = false;
        selectedNode = ({});
        showDeliverables = false;
        showRequirements = true;
        taskPane.inspectVersionExecution(workflow, task || "");
    }
    function openWorkspace() {
        if (!canNavigate(function(){root.openWorkspace()})) return;
        workspaceActive=true;
        showRequirements=false;
        showDeliverables=false;
        selectedNode=({});
        taskPane.selectedWorkflow="";
        taskPane.selectedRequirement="";
    }
    function openDesigner(mode,version,run) {
        workspaceActive=false;
        if (gallery || group) {
            root.newProjectRequested();
            return;
        }
        selectedNode = ({});
        showDeliverables = false;
        showRequirements = false;
        workflowDesigner.begin(controller.currentProjectId, controller.teamRuntime.employeeOverview(controller.currentProjectId, ""));
        workflowDesigner.viewMode=mode || 0;
        if(version)workflowDesigner.loadPublished(version);
        if(run)workflowDesigner.inspectRun(run);
    }
    signal overviewRequested()
    signal filesRequested()
    signal teamRequested(bool projectOnly)
    signal newProjectRequested()
    readonly property var allRows: controller.projects.rows
    readonly property var project: allRows.find(row => row.kind === ProjectNavigator.ProjectRow && row.project === controller.currentProjectId) || ({})
    readonly property bool gallery: controller.currentProjectId === "inbox"
    readonly property bool group: project.organizationKind === 2
    readonly property var repositories: allRows.filter(row => row.kind === ProjectNavigator.ProjectRow && !row.sampleGroup && row.project !== "inbox" && (root.gallery ? !row.parentGroup : row.parentGroup === controller.currentProjectId))
    readonly property bool firstProject: gallery && !repositories.length && !projectSearch.text.trim()
    readonly property var visibleRepositories: repositories.filter(row => (row.title || "").toLowerCase().includes(projectSearch.text.trim().toLowerCase()))
    // 同工作区切换会话也会发出工作区通知。先比较标识，避免重建项目索引和逐行跨进程读取。
    readonly property string listingProject: controller.currentProjectId
    readonly property string listingWorkspace: controller.currentWorkspaceId
    readonly property var workspaces: allRows.filter(row => row.kind === ProjectNavigator.WorkspaceRow && row.project === root.listingProject)
    readonly property var taskSessions: new Set((controller.teamRuntime ? controller.teamRuntime.data.bindings || [] : []).filter(b => b.project === root.listingProject).map(b => b.session))
    readonly property var conversations: allRows.filter(row => row.kind === ProjectNavigator.SessionRow && !taskSessions.has(row.session) && !row.sample && row.project === root.listingProject && (!root.listingWorkspace || row.workspace === root.listingWorkspace))
    property alias selectedWorkflow: taskPane.selectedWorkflow
    property alias selectedRequirement: taskPane.selectedRequirement
    readonly property bool taskActive: (!!taskPane.selectedWorkflow || !!taskPane.selectedRequirement) && !root.gallery && !root.group
    readonly property bool boardActive: !workspaceActive && !gallery && !group && !showRequirements && !showDeliverables && !taskActive
    property var selectedNode: ({})
    readonly property bool nodeActive: !!selectedNode.id
    readonly property bool detailActive: workspaceActive || taskActive || boardActive || nodeActive || showDeliverables || showRequirements
    readonly property var taskDirectory: root.controller.directory
    onVisibleChanged: {
        if (visible) taskDirectory.reload()
        else { stageLocation.stop(); stageDeadline.stop(); pendingStage = null }
    }
    property bool workspaceActive: false
    property alias workspaceHost: workspaceCanvas
    readonly property real designerTop: {const width=availableWidth;const rowY=projectSections.y;return projectSections.mapToItem(root,0,projectSections.height).y+12}
    property bool showRequirements: true
    property bool showDeliverables: false
    property bool showConversations: false
    property int conversationLimit: 30
    onConversationsChanged: conversationLimit = 30
    Connections { target: root.controller; function onWorkspaceChanged() { root.indexRequested = false; root.showConversations = false; root.selectedNode=({}); root.showDeliverables=false; projectSearch.clear() } }
    // 仅普通项目概览把标题和工具交给窗口，项目组、任务与节点保留自己的导航。
    property bool headerInWindow: false
    function openProjectTools(anchor) {
        tools.popup(anchor, 0, anchor.height)
    }
    function addWorkspace() {
        if (root.group) folders.present(root.controller.currentProjectId)
        else { folder.projectId = root.controller.currentProjectId; folder.open() }
    }
    FolderDialog {
        id: folder
        property string projectId
        title: Design.UiText.get("添加工作区目录")
        onAccepted: root.controller.projects.bindWorkspace(projectId, selectedFolder)
    }
    Design.FolderWorkspaceDialog { id: folders; chat: root.controller }
    Design.ProjectTaskDialog { id: task; navigator: root.controller.projects }
    Design.WorkflowDesigner { id: workflowDesigner; workspaceMode: true; workspaceTop: root.designerTop; controller: root.controller; runtime: root.controller.teamRuntime; parent: root }
    Design.ContextMenu {
        id: tools
        Design.ContextMenuItem { visible: !root.gallery && !root.group; text: Design.UiText.get("流程设计器"); enabled: root.controller.projects.writable; onTriggered: root.openDesigner() }
        Design.ContextMenuItem { text: Design.UiText.get(root.gallery ? "团队工作台" : "当前项目团队"); onTriggered: root.teamRequested(!root.gallery) }
        Design.ContextMenuItem { visible: root.gallery; text: Design.UiText.get("添加工作区目录"); enabled: root.controller.projects.writable; onTriggered: root.addWorkspace() }
        MenuSeparator {}
        Design.ContextMenuItem { text: Design.UiText.get(root.showConversations ? "收起记录" : "会话记录"); onTriggered: root.showConversations = !root.showConversations }
    }
    clip: true; contentWidth: availableWidth
    ColumnLayout {
        id: projectBody
        // 项目内切换只过渡内容，侧栏、滚动位置和已有页面实例保持原状。
        transform: Design.EntranceMotion {
            id: projectMotion
            targetItem: projectBody
            stationary: true
            contentKey: root.nodeActive ? "node" : root.taskActive ? "task" : root.showDeliverables ? "files"
                      : root.boardActive ? "flow" : root.showRequirements ? "requirements" : "projects"
        }
        opacity: projectMotion.contentOpacity
        width: Math.max(0, root.availableWidth - 48); x: 24; spacing: 16
        Design.WindowHeadingRow {
            visible: !root.headerInWindow && !root.taskActive && !root.nodeActive
            Layout.fillWidth: true
            Design.InterfaceLabel {
                Layout.fillWidth: true; Layout.minimumWidth: 0
                text: root.gallery ? Design.UiText.get("项目") : (root.project.title || "")
                font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium; color: Design.Theme.text
                elide: Text.ElideRight; textFormat: Text.PlainText
            }
            Design.DialogAction {
                id: primaryAction; visible: !root.firstProject; primary: root.gallery || root.group; text: Design.UiText.get(root.gallery ? "新建项目" : root.group ? "文件夹工作区…" : "打开工作区")
                enabled: root.controller.projects.writable
                onClicked: { if(root.gallery)root.newProjectRequested(); else if(root.controller.workspacePath)root.filesRequested(); else root.addWorkspace() }
            }
            Design.DialogAction { id: more; quiet: true; text: Design.UiText.get("更多工具"); onClicked: root.openProjectTools(more) }
        }
        Design.InterfaceLabel { visible: !!root.controller.errorMessage; text: Design.UiText.error(root.controller.errorMessage); Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.warning; textFormat: Text.PlainText }
        RowLayout {
            visible: (root.gallery || root.group) && (root.repositories.length > 0 || !!projectSearch.text.trim()); Layout.fillWidth: true; spacing: 12
            Design.InterfaceLabel { text: Design.UiText.get(root.group ? "成员仓库" : "全部项目") + " · " + root.visibleRepositories.length; color: Design.Theme.text; font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium; Layout.fillWidth: true }
            Design.DialogInput { id: projectSearch; Layout.preferredWidth: Math.min(250, root.availableWidth * 0.45); maximumLength: 120; placeholderText: Design.UiText.get("搜索项目"); Accessible.name: placeholderText }
        }
        Repeater {
            model: root.gallery || root.group ? root.visibleRepositories : []
            delegate: Design.ProjectEntryCard {
                required property var modelData
                Layout.fillWidth: true; implicitHeight: 72
                title: modelData.title; detail: Design.UiText.get(modelData.organizationKind === 2 ? "查看成员仓库" : root.controller.projects.writable ? "打开需求会话" : "进入项目工作台"); iconName: modelData.organizationKind === 2 ? "workspace" : "folder"
                onClicked: root.projectRequested(modelData.project)
            }
        }
        Design.ConversationStart {
            id: start
            visible: root.gallery && ((root.firstProject && !root.workspaces.length) || hasInput || importing)
            Layout.fillWidth: true
            Layout.maximumWidth: Design.ChatPreferences.textWidth
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredHeight: Math.max(240, root.availableHeight * 0.75)
            scope: "new-project"
            deliveryRuntime: root.controller.teamRuntime
            deliveryProject: root.gallery ? "inbox" : ""
            onDeliveryOpened: (project,requirement) => root.deliveryOpened(project,requirement)
            title: Design.UiText.get("今天想完成什么？")
            hint: Design.UiText.get("描述你想完成的目标…")
            writable: root.controller.projects.writable
            action: Design.UiText.get("新建项目")
            onRequested: root.startRequested(draft)
        }
        Design.WorkbenchEmptyState {
            visible: !(start.visible && root.firstProject) && (root.gallery || root.group) && !root.visibleRepositories.length; Layout.fillWidth: true
            prominent: root.firstProject && !root.workspaces.length
            Layout.preferredHeight: prominent ? Math.max(implicitHeight, root.availableHeight * 0.72) : implicitHeight
            heading: Design.UiText.get(projectSearch.text.trim() ? "没有匹配的项目" : root.group ? "尚未添加成员仓库" : "从一个项目开始")
            description: Design.UiText.get(projectSearch.text.trim() ? "尝试其他项目名称。" : root.group ? "添加文件夹工作区，组织这个项目组的仓库。" : "创建项目，选择数字员工，一起讨论需求。")
            actionText: Design.UiText.get(projectSearch.text.trim() ? "清除搜索" : root.group ? "文件夹工作区…" : "新建项目")
            actionEnabled: !!projectSearch.text.trim() || root.controller.projects.writable
            onActionRequested: { if(projectSearch.text.trim())projectSearch.clear(); else if(root.group)root.addWorkspace(); else root.newProjectRequested() }
        }
        Design.InterfaceLabel { visible: !root.detailActive && !root.gallery && !!root.controller.workspacePath; Layout.fillWidth: true; text: Design.UiText.get("工作目录") + " · " + root.controller.workspacePath; textFormat: Text.PlainText; elide: Text.ElideMiddle; color: Design.Theme.secondary }
        RowLayout {
            id:projectSections
            visible: !root.gallery && !root.group && !root.nodeActive
            Layout.fillWidth: true
            spacing: 24
            // 当前视图从工作台状态派生。沿用原导航入口，保留草稿离开确认和工作区归属。
            Design.DialogAction {
                id: sectionPicker
                quiet: true
                readonly property int section: root.showDeliverables || root.workspaceActive ? 2 : root.showRequirements ? 0 : 1
                text: Design.UiText.get(["需求", "流程", "成果"][section]) + "  ▾"
                Accessible.name: "项目视图 · " + text
                onClicked: sectionMenu.popup(sectionPicker, 0, sectionPicker.height)
                Design.ContextMenu {
                    id: sectionMenu
                    implicitWidth: 168
                    Design.ContextMenuItem {
                        text: Design.UiText.get("需求")
                        iconName: sectionPicker.section === 0 ? "check" : ""
                        onTriggered: root.projectChatRequested()
                    }
                    Design.ContextMenuItem {
                        text: Design.UiText.get("流程")
                        iconName: sectionPicker.section === 1 ? "check" : ""
                        onTriggered: root.openSection(1)
                    }
                    Design.ContextMenuItem {
                        text: Design.UiText.get("成果")
                        iconName: sectionPicker.section === 2 ? "check" : ""
                        onTriggered: root.openDelivery()
                    }
                }
            }
            Item { Layout.fillWidth: true }
            Design.DialogAction {
                visible: root.boardActive && !runPanel.showing
                text: Design.UiText.get("展开流程图")
                quiet: true
                onClicked: root.overviewRequested()
            }
        }
        Rectangle { visible: !root.gallery && !root.group && !root.nodeActive; Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
        Design.ProjectDeliverables {
            Layout.preferredHeight: Math.max(320,root.availableHeight - 155)
            Layout.minimumWidth: 0
            visible: root.showDeliverables && !root.gallery && !root.group && !root.nodeActive
            Layout.fillWidth: true
            controller: root.controller
            onConversationRequested: (run,id) => root.resumeDelivery(run,id)
            onNodeRequested: (release, record) => root.openNode(release, record)
        }
        Item {
            id:workspaceCanvas
            visible:root.workspaceActive
            Layout.fillWidth:true
            Layout.preferredHeight:Math.max(300,root.availableHeight-150)
        }
        Design.ProjectRunPanel {
            id: runPanel
            visible: root.boardActive && !root.nodeActive
            Layout.fillWidth: true; Layout.minimumWidth: 0; Layout.maximumWidth: 900; Layout.alignment: Qt.AlignHCenter
            controller: root.controller
            onExecutionRequested: (run,task) => root.openExecution(run,task)
            onOverviewRequested: frozen.show(record.id)
        }
        Design.ConversationFlowView {
            id: frozen
            parent: root
            controller: root.controller
            projectId: root.controller.currentProjectId
            onParticipationRequested: (run,token) => { close(); projectDecision.show(run,token) }
            onSessionRequested: session => { close(); root.controller.selectSession(session) }
        }
        Design.GraphParticipationDialog {
            id: projectDecision
            runtime: root.controller.teamRuntime
            onConversationOpened: session => root.controller.selectSession(session)
        }
        Design.ProjectVersionBoard {
            id: versionBoard; viewportHeight: root.availableHeight; visible: !runPanel.showing && !root.workspaceActive && !root.showDeliverables && !root.gallery && !root.group && !root.showRequirements && !root.taskActive && !root.nodeActive; Layout.fillWidth: true; controller: root.controller
            onEmployeeRequested: (member,project,task) => root.employeeRequested(member,project,task)
            onNodeRequested:(release,record)=>root.openNode(release,record)
            onRequirementsRequested: { root.indexRequested = true; root.showRequirements=true }
            onRequirementRequested: (requirement,revision) => root.openRequirement(requirement,revision)
            onExecutionRequested: (workflow,task) => root.openExecution(workflow,task)
        }
        Design.NodeWorkbench {
            visible:root.nodeActive;Layout.fillWidth:true;controller:root.controller;viewportHeight:root.availableHeight
            projectTitle:root.project.title || "";versionName:root.selectedRelease.name || ""
            releaseId:root.selectedNode.release || "";taskId:root.selectedNode.id || ""
            attempts:(root.selectedRelease.tasks || []).filter(t=>t.phase===root.selectedNode.phase && t.title===root.selectedNode.title).map((t,index)=>Object.assign({},t,{label:Design.UiText.format("第 %1 次执行",[index+1])+" · "+Qt.formatDateTime(new Date(t.createdAt),"MM-dd hh:mm")}))
            onEmployeeRequested:(member,project,task)=>root.employeeRequested(member,project,task)
            onAttemptRequested:task=>root.selectedNode=Object.assign({},root.selectedNode,{id:task})
            onBackRequested:root.selectedNode=({})
            onExecutionRequested:(workflow,task)=>root.openExecution(workflow,task)
        }
        Design.ProjectTaskPane { id: taskPane; visible: !root.nodeActive && !root.gallery && !root.group && !root.showDeliverables && (root.showRequirements || root.taskActive); Layout.fillWidth: true; controller: root.controller; configuration: taskDirectory.data; onConfigureRequested: root.teamRequested(true); onConversationRequested:requirement=>root.requirementConversationRequested(requirement); onStageLocated:target=>root.revealStage(target) }
        RowLayout {
            visible: !root.detailActive && ((!root.gallery && !root.group) || root.workspaces.length > 0); Layout.fillWidth: true; spacing: 12
            Design.InterfaceLabel { text: Design.UiText.get(root.gallery ? "未归档工作区" : "工作目录与工作树") + " · " + root.workspaces.length; color: Design.Theme.text; font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium; Layout.fillWidth: true }
            Repeater {
                model: !root.group && root.controller.currentWorkspaceId ? root.controller.projects.taskProviders : []
                delegate: Design.DialogAction {
                    required property var modelData
                    text: Design.UiText.get(modelData.title); enabled: root.controller.projects.writable
                    onClicked: { task.provider=modelData.id; task.title=modelData.title; task.project=root.controller.currentProjectId; task.initialWorkspace=root.controller.currentWorkspaceId; task.open() }
                }
            }
        }
        Repeater {
            model: root.detailActive ? [] : root.workspaces
            delegate: Design.ProjectEntryCard {
                required property var modelData
                Layout.fillWidth: true; implicitHeight: 72
                title: modelData.launch?.name || modelData.title; detail: modelData.path; iconName: "branch"
                checked: modelData.workspace === root.controller.currentWorkspaceId
                badge: modelData.launch?.name ? (modelData.state === 2 ? Design.UiText.get("已清理") : modelData.state === 1 ? Design.UiText.get("已归档") : "") : ""
                onClicked: root.controller.openProject(modelData.project, modelData.workspace)
            }
        }
        Design.WorkbenchEmptyState {
            visible: !root.detailActive && !root.gallery && !root.group && !root.workspaces.length; Layout.fillWidth: true; iconName: "branch"
            heading: Design.UiText.get("还没有工作目录")
            description: Design.UiText.get("添加目录后，可浏览文件或创建独立任务工作树。")
            actionText: Design.UiText.get(root.group ? "文件夹工作区…" : "添加工作区目录"); actionEnabled: root.controller.projects.writable
            onActionRequested: root.addWorkspace()
        }
        Rectangle { visible: !root.detailActive && ((!root.gallery && !root.group) || root.conversations.length > 0 || root.showConversations); Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border; Layout.topMargin: 6 }
        RowLayout {
            visible: !root.detailActive && ((!root.gallery && !root.group) || root.conversations.length > 0 || root.showConversations); Layout.fillWidth: true
            Design.InterfaceLabel { text: Design.UiText.get(root.gallery ? "未归档会话" : "其他项目会话") + " · " + root.conversations.length; color: Design.Theme.secondary; Layout.fillWidth: true; elide: Text.ElideRight }
            Design.DialogAction { text: Design.UiText.get(root.showConversations ? "收起记录" : "展开记录"); quiet: true; onClicked: root.showConversations = !root.showConversations }
        }
        Flow {
            visible: !root.detailActive && root.showConversations; Layout.fillWidth: true; spacing: 6
            Design.DialogAction { text: Design.UiText.get("新建项目会话"); enabled: root.controller.projects.writable && (!root.group || !!root.controller.currentWorkspaceId); onClicked: root.controller.newGroupSession(root.controller.currentProjectId,root.controller.currentWorkspaceId) }
            Design.DialogAction { visible: !!root.controller.currentWorkspaceId; text: Design.UiText.get("全部项目会话"); onClicked: { root.controller.openProject(root.controller.currentProjectId); root.showConversations=true } }
        }
        Repeater {
            model: !root.detailActive && root.showConversations ? root.conversations.slice(0,root.conversationLimit) : []
            delegate: Design.ProjectEntryCard {
                required property var modelData
                Layout.fillWidth: true; title: modelData.title
                detail: root.workspaces.find(w => w.workspace === modelData.workspace)?.title || Design.UiText.get("未绑定工作树"); iconName: "chat"
                onClicked: root.controller.selectSession(modelData.session)
            }
        }
        Design.DialogAction { visible: !root.detailActive && root.showConversations && root.conversationLimit < root.conversations.length; text: Design.UiText.get("显示更多会话"); onClicked: root.conversationLimit += 30 }
        Design.InterfaceLabel { visible: !root.detailActive && root.showConversations && !root.conversations.length; text: Design.UiText.get("此项目还没有会话，按需新建，不会自动生成聊天。"); Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.secondary }
        Item { implicitHeight: 10 }
    }
}
