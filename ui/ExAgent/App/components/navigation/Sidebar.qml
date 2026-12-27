pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Layouts
import ExAgent.App as Design
import ExAgent.Chat
import "ProjectTaskPresentation.js" as Tasks
import "ProjectConversationTree.js" as Conversations

Rectangle {
    id: root
    required property QtObject controller
    required property Design.PiniMascot mascot
    signal contextRequested(string project, string workspace)
    signal sessionRequested(string session)
    signal homeRequested(string project)
    signal stepRequested(string project, string workflow, string task, bool acceptance)
    property string selectedStep: ""
    property string navigationError: ""
    onActiveSectionChanged: navigationError = ""
    signal chatCreated()
    property bool inRequirement: false
    property var threadWorkspace: null
    property string threadTask: ""
    signal threadHomeRequested(bool progress)
    property bool browsingProjects: true
    readonly property string batchId: {
        const w = threadWorkspace
        if (resourceMode || !w || w.projectId !== treeProject) return ""
        // 从全部项目跳至另一需求时，原页面只作返回来源，不能投影旧线程或待办。
        if (!inRequirement && (!w.followThread || !threadTask ||
            !(w.deliverySummary.batch.id ? w.deliverySummary.rows.some(t => t.id === threadTask) :
                w.classicThreads.some(t => t.task === threadTask)))) return ""
        return w.threadScope
    }
    // 左栏模式由用户决定。异步加载、刷新批次和重选当前需求都不能改写用户的选择。
    readonly property var collaborationEntries: conversationIndex.entries.filter(row => !!row.requirementId)
    readonly property bool canBrowseThreads: !!batchId || collaborationEntries.length > 0
    readonly property bool threads: !browsingProjects && canBrowseThreads
    onTreeProjectChanged: browsingProjects = true
    onResourceModeChanged: browsingProjects = true
    // 通过按钮、搜索结果或会话恢复进入协作时均收起只属于项目树的筛选框。
    onThreadsChanged: if (threads && searchInput.visible) {
        searchInput.clear()
        searchInput.visible = false
    }
    onThreadTaskChanged: navigationError = ""
    Connections {
        target: root.threadWorkspace?.deliverySummary || null
        function onFailureChanged() {
            if (root.threadTask) root.navigationError = root.threadWorkspace.deliverySummary.failure
        }
    }
    signal collapseRequested
    signal teamRequested(var anchor)
    signal templatesRequested
    signal jumpRequested
    signal connectionsRequested(var anchor)
    signal workspaceRequested(var anchor)
    signal settingsRequested(var anchor)
    signal overviewRequested
    signal pluginsRequested
    signal inboxRequested
    property var beforeNavigate: null
    function navigate(action) {
        if (!beforeNavigate || beforeNavigate(action))
            action();
    }
    property int activeSection: 0
    property int unread: 0
    property int pendingCount: 0
    signal workflowRequested(string project, string workflow, string workspace)
    property string workflowSelection: ""
    property string requirementSelection: ""
    signal requirementRequested(string project, string requirement)
    readonly property var taskDirectory: root.controller.directory
    Connections {
        target: root.controller
        function onWorkspaceChanged() {
            root.navigationError = "";
            Qt.callLater(root.refreshDirectory)
        }
    }
    // 合并同一轮项目与会话变化引发的重复读取。派发及访问权限仍由运行时即时校验。
    function refreshDirectory() { taskDirectory.reload() }
    property alias searchField: searchInput
    property var sleepingWorkspaces: []
    property var folded: ({})
    property int navigationMode: 0 // 0正式项目、2开发者展示资源；不再提供独立聊天模式。
    readonly property bool resourceMode: navigationMode === 2
    Connections {
        target: Design.WorkbenchPreferences
        function onDeveloperModeChanged() {
            if (Design.WorkbenchPreferences.developerMode !== 1 && root.resourceMode)
                root.navigationMode = 0;
        }
    }
    readonly property var resourceEntries: controller.resourceConversations
    // 同一次导航投影复用同一份运行数据，避免需求与任务分别读取不同修订。
    readonly property var runtime: controller.teamRuntime
    // 技能可在组建团队前安装，打开时保持当前项目与会话不变。
    Design.SkillCenter { id: skillCenter; runtime: root.runtime }
    // sessionChanged 也会触发 workspaceChanged，先按实际 ID 去重，避免同项目切换反复重建整棵树。
    readonly property string treeProject: controller.currentProjectId
    readonly property string treeWorkspace: controller.currentWorkspaceId
    // 任务分组只依赖项目、账本和任职。折叠、输入搜索词和切换同项目会话复用同一份投影。
    readonly property var conversationIndex: {
        const project = root.treeProject
        if (resourceMode || !project) return { groups: [], entries: [] }
        const snapshot = root.runtime?.data || {}
        const groups = Tasks.build(snapshot, taskDirectory.data, project)
        const entries = Conversations.rows(snapshot, project, Tasks.requirements(snapshot, project),
            groups, 0, ProjectNavigator.WorkspaceRow, key => Design.UiText.get(key))
        return { groups, entries }
    }
    readonly property var projectRows: {
        const sleeping = new Set(sleepingWorkspaces);
        const source = controller.projects.rows;
        const exampleProjects = new Set(source.filter(row => row.sample).map(row => row.project));
        const exampleWorkspaces = new Set(source.filter(row => row.sample).map(row => row.workspace));
        const exampleUnbound = new Set(source.filter(row => row.sample && !row.workspace).map(row => row.project));
        for (const row of source)
            if (exampleProjects.has(row.project) && row.parentGroup)
                exampleProjects.add(row.parentGroup);
        let all = source.filter(row => resourceMode ? (row.kind === ProjectNavigator.SessionRow ? row.sample : row.sampleGroup || (row.kind === ProjectNavigator.ProjectRow ? exampleProjects.has(row.project) : row.kind === ProjectNavigator.UnboundRow ? exampleUnbound.has(row.project) : exampleWorkspaces.has(row.workspace))) : !row.sample && !row.sampleGroup && row.kind !== ProjectNavigator.SessionRow && row.kind !== ProjectNavigator.UnboundRow).map(row => sleeping.has(row.path) ? Object.assign({}, row, {
                title: row.title + " · 有休眠终端"
            }) : row);
        if (!resourceMode) {
            const grouped = conversationIndex.groups
            const projected = [];
            for (const row of all) {
                // 有团队任务时，普通目录留在项目概览，避免把目录名误认为任务名。
                if (grouped.length && row.project === root.treeProject && row.kind === ProjectNavigator.WorkspaceRow && !row.launch?.name)
                    continue;
                projected.push(row);
                if (row.kind !== ProjectNavigator.ProjectRow || row.project !== root.treeProject)
                    continue;
                const offset = (row.depth || 0) + 1
                // 只读时保留已有需求与历史会话，仅省略可发起新会话的项目入口。
                for (const entry of conversationIndex.entries) {
                    if (entry.projectHome && (row.project === "inbox" || row.organizationKind === 2 || !controller.projects.writable)) continue
                    projected.push(Object.assign({}, entry, {depth: offset + entry.depth}))
                }
                for (const task of grouped.filter(g => !g.requirement))
                    projected.push({
                        kind: ProjectNavigator.WorkspaceRow,
                        project: row.project,
                        workspace: "",
                        title: task.title,
                        depth: (row.depth || 0) + 1,
                        navigationKey: task.id,
                        historyOnly: Tasks.historical(task),
                        taskWorkflow: task.id,
                        taskWorkspace: task.tasks[0]?.workspace || ""
                    });
            }
            all = projected;
        }
        if (resourceMode && Design.WorkbenchPreferences.developerMode === 1 && resourceEntries.length) {
            all.push({
                kind: ProjectNavigator.ProjectRow,
                project: "@resources",
                workspace: "",
                title: "历史资源"
            });
            for (const item of resourceEntries)
                all.push({
                    kind: ProjectNavigator.SessionRow,
                    project: "@resources",
                    workspace: "",
                    resource: item.id,
                    title: item.title
                });
        }
        return all
    }
    // 收起需求后保留当前回合的父级定位，不打开会话、不改变草稿或滚动位置。
    readonly property string activeParent: selectedStep
        ? projectRows.find(item => item.stepId === selectedStep && item.project === controller.currentProjectId)?.parentNavigationKey || "" : ""
    readonly property string activeHistory: selectedStep
        ? projectRows.find(item => item.stepId === selectedStep && item.project === treeProject)?.historyKey || "" : ""
    readonly property var rows: {
        const all = projectRows
        const query = searchInput.text.trim().toLocaleLowerCase();
        const archived = new Set(all.filter(item => item.kind === ProjectNavigator.WorkspaceRow && item.state > 0).map(item => item.workspace));
        const matches = new Set();
        const closed = new Set(all.filter(r => (r.requirementId || r.historySection) && (folded[r.navigationKey] ?? r.initiallyClosed)).map(r => r.navigationKey));
        if (query)
            for (const item of all) {
                if ((item.title + " " + (item.searchTitle || "")).toLocaleLowerCase().includes(query)) {
                    matches.add(item.project);
                    if (item.parentGroup)
                        matches.add(item.parentGroup);
                    if (item.workspace)
                        matches.add(item.workspace);
                    if (item.parentNavigationKey)
                        matches.add(item.parentNavigationKey);
                    if (item.navigationKey)
                        matches.add(item.navigationKey);
                }
            }
        return all.filter(item => {
            if (!query && item.historyOnly) return false
            if (query)
                return (item.title + " " + (item.searchTitle || "")).toLocaleLowerCase().includes(query) || (item.kind === ProjectNavigator.ProjectRow && matches.has(item.project)) || (item.kind === ProjectNavigator.WorkspaceRow && (matches.has(item.workspace) || matches.has(item.navigationKey))) || (item.kind === ProjectNavigator.UnboundRow && matches.has(item.navigationKey));
            if (!resourceMode && item.kind !== ProjectNavigator.ProjectRow && item.project !== root.treeProject)
                return false;
            if (item.parentGroup && folded[item.parentGroup])
                return false;
            if (item.historyKey && closed.has(item.historyKey)) return false
            if (item.roleSession && folded[item.parentNavigationKey] !== false)
                return false;
            if (item.parentNavigationKey && (folded[item.parentNavigationKey] || closed.has(item.parentNavigationKey)))
                return false;
            if (archived.has(item.workspace) && item.workspace !== root.treeWorkspace)
                return false;
            if (item.kind !== ProjectNavigator.ProjectRow && folded[item.project] !== false)
                return false;
            return item.kind !== ProjectNavigator.SessionRow || !item.workspace || !folded[item.workspace];
        });
    }
    function toggle(key: string) {
        const next = Object.assign({}, folded);
        const initiallyCollapsed = rows.some(row => (row.initiallyClosed && row.navigationKey === key) || row.taskWorkflow === key || row.kind === ProjectNavigator.ProjectRow && row.project === key);
        next[key] = !(next[key] === undefined ? initiallyCollapsed : next[key]);
        folded = next;
    }
    property var afterCreation: null
    function createProject(done = null, suggestedName = "") {
        if (createDialog.visible) return
        afterCreation = done
        createDialog.suggestion = suggestedName
        createDialog.open();
    }
    function showTasks() {
        root.navigate(function(){taskLinks.present()});
    }
    function showSearch() {
        browsingProjects = true
        searchInput.visible = true;
        searchInput.forceActiveFocus();
    }
    // 高度不足时把管理入口收回同一菜单，保留项目树与协作列表的滚动空间。
    readonly property bool fullNavigation: height >= (Design.WorkbenchPreferences.developerMode === 1 ? 700 : 610)
    gradient: Gradient {
        GradientStop { position: 0; color: Design.Theme.railTop }
        GradientStop { position: 0.68; color: Design.Theme.railBackground }
        GradientStop { position: 1; color: Design.Theme.railTop }
    }
    component RailLink: Design.SidebarNavigationItem {
        railStyle: true
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: 38
    }
    Design.BrandRibbon {
        // 装饰仅占项目树下方的空白，不参与滚动、焦点和事件分发。
        visible: tree.visible && tree.height - tree.contentHeight > height + 18
        width: root.width
        height: Math.min(146, width * 0.62)
        y: navigationColumn.y + tree.y + tree.height - height
    }
    Design.ProjectGroupDialog {
        id: importGroup
        chat: root.controller
    }
    Design.ProjectGroupManageDialog {
        id: groupManager
        chat: root.controller
    }
    Design.FolderWorkspaceDialog {
        id: groupFolders
        chat: root.controller
    }
    Design.WorkspaceTasksDialog {
        id: taskLinks
        chat: root.controller
    }
    Design.WorktreeResourcesDialog {
        id: resourcesDialog
        navigator: root.controller.projects
        onOpenHistory: (project, workspace) => {
            if (root.folded[project])
                root.toggle(project);
            if (root.folded[workspace])
                root.toggle(workspace);
            root.navigate(function () {
                root.controller.openGroup(project, workspace);
            });
        }
    }
    FolderDialog {
        id: folder
        property string project
        title: "添加本地工作区"
        onAccepted: {
            const id = project, path = selectedFolder;
            root.navigate(function () {
                root.controller.projects.bindWorkspace(id, path);
            });
        }
    }
    Design.ProjectTaskDialog {
        id: taskDialog
        navigator: root.controller.projects
    }
    WorkbenchDialog {
        id: createDialog
        property string suggestion: ""
        onRejected: root.afterCreation = null
        preferredHeight: Design.Theme.dialogConfirmHeight
        title: Design.UiText.get("新建项目")
        anchors.centerIn: Overlay.overlay
        modal: true
        sizeClass: WorkbenchDialog.Compact
        standardButtons: Dialog.Ok | Dialog.Cancel
        onOpened: {
            standardButton(Dialog.Ok).text = Design.UiText.get("创建");
            standardButton(Dialog.Cancel).text = Design.UiText.get("取消");
            standardButton(Dialog.Ok).enabled = false;
            projectName.text = suggestion
            standardButton(Dialog.Ok).enabled = !!projectName.text.trim()
            projectName.forceActiveFocus();
        }
        onAccepted: {
            const name = projectName.text
            const done = root.afterCreation
            root.afterCreation = null
            root.navigate(function () {
                const previous = root.controller.currentProjectId
                root.controller.projects.createProject(name)
                const created = root.controller.currentProjectId
                // 等待项目列表更新，沿用普通项目的会话入口，失败或已切换时不抢走焦点。
                if (created && created !== previous && typeof done === "function" && done(created) === true) return
                if (created && created !== previous)
                    Qt.callLater(() => {
                        if (root.controller.currentProjectId === created)
                            root.contextRequested(created, "")
                    })
            });
        }
        contentItem: ColumnLayout {
            DialogInput {
                id: projectName
                Layout.fillWidth: true
                Accessible.name: placeholderText
                placeholderText: Design.UiText.get("项目名称")
                maximumLength: 120
                onTextChanged: if (createDialog.visible)
                    createDialog.standardButton(Dialog.Ok).enabled = text.trim().length > 0
                onAccepted: if (text.trim())
                    createDialog.accept()
            }
            Item {
                Layout.fillHeight: true
            }
        }
    }
    ColumnLayout {
        id: navigationColumn
        anchors.fill: parent
        anchors.margins: 14
        spacing: 5
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 42
            Layout.bottomMargin: root.fullNavigation ? 12 : 3
            spacing: 7
            Design.BrandMark {
                navigationMark: true
                mascot: root.mascot
                Layout.preferredWidth: 36
                Layout.preferredHeight: 36
            }
            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: "Pini Agent"
                color: Design.Theme.railText
                font.family: Design.Theme.font
                font.pixelSize: Design.Theme.pageTitleSize
                font.letterSpacing: -0.6
                font.weight: Font.DemiBold
                minimumPixelSize: Design.Theme.sectionSize
                fontSizeMode: Text.HorizontalFit
                elide: Text.ElideRight
            }
            Design.IconButton {
                navigationButton: true
                iconName: "search"
                tooltip: Design.UiText.get("搜索") + (Qt.platform.os === "osx" ? "  ⌘K" : "  Ctrl+K")
                onClicked: root.jumpRequested()
            }
        }
        ColumnLayout {
            visible: root.fullNavigation
            Layout.fillWidth: true
            Layout.bottomMargin: 10
            spacing: 4
            RailLink {
                iconName: "home"
                text: Design.UiText.get("项目工作台")
                enabled: !!root.treeProject
                onClicked: root.overviewRequested()
            }
            RailLink {
                iconName: "bell"
                text: Design.UiText.get("通知")
                checked: root.activeSection === 4
                badgeCount: root.unread
                onClicked: root.inboxRequested()
            }
            RailLink {
                id: teamsLink
                text: Design.UiText.get("团队")
                iconName: "team"
                checked: root.activeSection === 1
                badgeCount: root.pendingCount
                onClicked: root.teamRequested(teamsLink)
            }
            RailLink {
                text: Design.UiText.get("流程")
                iconName: "workflow"
                checked: root.activeSection === 2
                onClicked: root.templatesRequested()
            }
            RailLink {
                text: Design.UiText.get("Skill 中心")
                iconName: "grid"
                onClicked: skillCenter.open()
            }
            RailLink {
                id: linksLink
                text: Design.UiText.get("连接")
                iconName: "link"
                checked: root.activeSection === 3
                onClicked: root.connectionsRequested(linksLink)
            }
        }
        Rectangle { visible: root.fullNavigation; Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
        RowLayout {
            Layout.fillWidth: true
            spacing: 4
            Layout.preferredHeight: 40
            Design.SidebarModeButton {
                railStyle: true
                Layout.minimumWidth: 0
                Layout.fillWidth: true
                Layout.preferredWidth: 74
                captionSize: Design.Theme.bodySize
                text: Design.UiText.get("项目")
                checked: !root.threads
                onClicked: root.browsingProjects = true
            }
            Design.SidebarModeButton {
                railStyle: true
                Layout.minimumWidth: 0
                Layout.fillWidth: true
                Layout.preferredWidth: 74
                captionSize: Design.Theme.bodySize
                text: Design.UiText.get("正在协作")
                checked: root.threads
                enabled: root.canBrowseThreads
                opacity: enabled ? 1 : 0.5
                onClicked: root.browsingProjects = false
            }
            Design.IconButton {
                navigationButton: true
                iconName: "plus"
                tooltip: Design.UiText.get("新建项目")
                enabled: root.controller.projects.writable
                onClicked: projectMenu.popup()
                Design.ContextMenu {
                    id: projectMenu
                    Design.ContextMenuItem {
                        iconName: "plus"
                        text: "新建项目"
                        shortcutLabel: Qt.platform.os === "osx" ? "⌘N" : "Ctrl+N"
                        onTriggered: root.createProject()
                    }
                    Design.ContextMenuItem {
                        iconName: "download"
                        text: "导入多仓库项目组"
                        enabled: !!root.controller.projectGroups
                        onTriggered: importGroup.open()
                    }
                    Design.ContextMenuItem {
                        iconName: "search"
                        text: "筛选项目资源"
                        onTriggered: root.showSearch()
                    }
                    Design.ContextMenuItem {
                        iconName: "workspace"
                        text: "工作区工具"
                        onTriggered: root.workspaceRequested(root.fullNavigation ? linksLink : management)
                    }
                }
            }
        }
        TextField {
            id: searchInput
            visible: false
            Layout.fillWidth: true
            placeholderText: Design.UiText.get("筛选项目与工作树")
            Keys.onEscapePressed: {
                clear();
                visible = false;
            }
        }
        Flow {
            visible: Design.WorkbenchPreferences.developerMode === 1
            Layout.fillWidth: true
            spacing: 4
            Design.SidebarModeButton {
                railStyle: true
                text: Design.UiText.get("项目层级")
                checked: root.navigationMode === 0
                onClicked: root.navigationMode = 0
            }
            Design.SidebarModeButton {
                railStyle: true
                visible: Design.WorkbenchPreferences.developerMode === 1
                text: Design.UiText.get("展示资源")
                checked: root.resourceMode
                onClicked: root.navigationMode = 2
            }
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true
            visible: !!root.navigationError
            text: Design.UiText.error(root.navigationError)
            wrapMode: Text.Wrap
            color: Design.Theme.railWarning
        }
        Loader {
            Layout.fillWidth: true; Layout.fillHeight: true
            Layout.minimumHeight: 0; Layout.minimumWidth: 0
            // 同批次切换只隐藏列表；离开批次后释放，避免继续展示旧项目员工。
            active: !!root.batchId
            visible: root.threads && active
            opacity: visible ? 1 : 0.88
            Behavior on opacity { enabled: Design.Theme.motionEnabled; NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
            sourceComponent: Design.ThreadSidebar {
                onProjectsRequested: root.browsingProjects = true
                workspace: root.threadWorkspace
                taskId: root.threadTask
                onStepRequested: (workflow,task,acceptance) =>
                    root.stepRequested(root.treeProject,workflow,task,acceptance)
                onHomeRequested: progress => root.threadHomeRequested(progress)
            }
        }
        // 尚未打开具体需求时，先从当前项目的授权目录选取，不能回放上个项目的员工。
        ListView {
            visible: root.threads && !root.batchId
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            clip: true
            spacing: 2
            model: visible ? root.collaborationEntries : []
            delegate: Design.SidebarNavigationItem {
                railStyle: true
                required property var modelData
                width: ListView.view.width
                text: modelData.searchTitle || modelData.title
                iconName: "chat"
                checked: root.inRequirement && root.requirementSelection === modelData.requirementId
                onClicked: if (!checked) root.requirementRequested(modelData.project, modelData.requirementId)
            }
        }
        ListView {
            id: tree
            Layout.leftMargin: -8
            Layout.rightMargin: -8
            visible: !root.threads
            spacing: 2
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            reuseItems: true
            model: root.rows
            opacity: visible ? 1 : 0.88
            Behavior on opacity { enabled: Design.Theme.motionEnabled; NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
            property bool pixelWheelEnabled: true
            property bool pixelWheelAnimated: Design.Theme.motionEnabled
            readonly property bool pixelWheelMoving: wheel.kineticRunning
            function pixelScrollBy(x: real, y: real): point {
                return Qt.point(0, wheel.consumePixels(y));
            }
            signal pixelScrollStarted
            Design.SmoothWheel {
                id: wheel
                view: tree
            }
            ScrollBar.vertical: ScrollBar {
                width: 4
            }
            delegate: Design.ProjectTreeRow {
                required property var modelData
                entry: modelData
                width: tree.width
                height: entry.conversationLeaf || entry.requirementId ? 36 : project ? projectHeight : 42
                readonly property string key: entry.navigationKey || entry.workspace || entry.project
                readonly property bool library: entry.project === "@resources"
                writable: !entry.historySection && !entry.conversationLeaf && !library && !entry.taskWorkflow && !entry.requirementId && root.controller.projects.writable
                collapsed: entry.taskWorkflow || entry.kind === ProjectNavigator.ProjectRow ? root.folded[key] !== false : (root.folded[key] ?? !!entry.initiallyClosed)
                canMove: !root.controller.previewMode && entry.project === root.controller.currentProjectId && entry.workspace !== root.controller.currentWorkspaceId
                selected: {
                    if (root.activeSection !== 0) return false
                    if (root.controller.previewMode) return !!entry.resource && entry.resource === root.controller.currentResourceId
                    if (entry.project !== root.controller.currentProjectId) return false
                    if (root.inRequirement) {
                        if (root.folded[entry.project] !== false) return entry.kind === ProjectNavigator.ProjectRow
                        return root.requirementSelection ? entry.requirementId === root.requirementSelection : !!entry.projectHome
                    }
                    if (entry.historySection) return collapsed && !searchInput.text.trim() && key === root.activeHistory
                    if (entry.stepId) return !!root.controller.currentSessionId && entry.stepId === root.selectedStep
                    if (entry.requirementId && root.selectedStep && root.controller.currentSessionId)
                        return collapsed && !searchInput.text.trim() && key === root.activeParent
                    if (entry.requirementId) return entry.requirementId === root.requirementSelection && !root.workflowSelection && !root.controller.currentSessionId
                    if (entry.taskWorkflow) return entry.taskWorkflow === root.workflowSelection && !root.controller.currentSessionId
                    if (entry.session) return entry.session === root.controller.currentSessionId
                    if (root.selectedStep && root.controller.currentSessionId) return entry.kind === ProjectNavigator.ProjectRow && root.folded[entry.project] !== false
                    return root.controller.currentWorkspaceId ? entry.kind === ProjectNavigator.WorkspaceRow && entry.workspace === root.controller.currentWorkspaceId : entry.kind === ProjectNavigator.ProjectRow
                }
                // 左右键只控制当前分组，叶子节点保持原有回车打开语义。
                Keys.onRightPressed: event => {
                    event.accepted = expandable && collapsed
                    if (event.accepted) toggled()
                }
                Keys.onLeftPressed: event => {
                    event.accepted = expandable && !collapsed
                    if (event.accepted) toggled()
                }
                onToggled: {
                    root.navigationError = ""
                    if (entry.kind === ProjectNavigator.ProjectRow && !root.resourceMode && !projectGroup &&
                            entry.project !== root.controller.currentProjectId && entry.project !== "inbox") {
                        const project = entry.project
                        root.navigate(() => {
                            root.contextRequested(project, "")
                            if (root.controller.currentProjectId === project && root.folded[project] !== false) root.toggle(project)
                        })
                        return
                    }
                    root.toggle(key)
                }
                onOpened: {
                    root.navigationError = ""
                    if (entry.historySection) { root.toggle(key); return }
                    if (entry.projectHome) { root.homeRequested(entry.project); return }
                    if (entry.stepId) { root.stepRequested(entry.project, entry.taskWorkflow, entry.stepId, !!entry.acceptance); return }
                    if (entry.requirementId) {
                        const project = entry.project, requirement = entry.requirementId
                        if (collapsed) root.toggle(key)
                        if (root.inRequirement && root.requirementSelection === requirement &&
                                root.treeProject === project && root.activeSection === 0) {
                            return
                        }
                        root.requirementRequested(project, requirement)
                        return;
                    }
                    if (entry.taskWorkflow) {
                        const workspace = root.controller.projects.rows.find(r => r.kind === ProjectNavigator.WorkspaceRow && r.project === entry.project && r.workspace === entry.taskWorkspace && r.state === 0);
                        root.workflowRequested(entry.project, entry.taskWorkflow, workspace ? workspace.workspace : "");
                        return;
                    }
                    if (entry.resource) {
                        const resource = entry.resource;
                        root.navigate(function () {
                            root.controller.loadResourceConversation(resource);
                        });
                    } else if (library || entry.kind === ProjectNavigator.UnboundRow)
                        root.toggle(key);
                    else if (entry.session) {
                        // 由宿主同时退出流程、团队或通知覆盖层，避免只改变后方会话。
                        root.sessionRequested(entry.session)
                    } else {
                        // 单击项目只切换项目；层级展开由独立箭头负责，避免导航突然变成长树。
                        if (entry.kind !== ProjectNavigator.ProjectRow && collapsed)
                            root.toggle(key);
                        root.contextRequested(entry.project, entry.workspace || "");
                    }
                }
                onNewChat: {
                    if (entry.organizationKind === 2 && entry.kind === ProjectNavigator.ProjectRow) {
                        groupFolders.present(entry.project);
                        return;
                    }
                    if (collapsed)
                        root.toggle(key);
                    const project = entry.project, workspace = entry.workspace;
                    root.navigate(function () {
                        const previous = root.controller.currentSessionId
                        root.controller.newGroupSession(project, workspace);
                        if (root.controller.currentSessionId && previous !== root.controller.currentSessionId)
                            root.chatCreated()
                    });
                }
                providers: root.controller.projects.taskProviders
                onResourceRequested: provider => resourcesDialog.showProject(provider, entry.project, entry.workspace)
                onTaskRequested: (provider, title) => {
                    const project = entry.project, workspace = entry.workspace;
                    root.navigate(function () {
                        taskDialog.provider = provider;
                        taskDialog.title = title;
                        taskDialog.project = project;
                        taskDialog.initialWorkspace = workspace;
                        taskDialog.open();
                    });
                }
                onFolderWorkspace: {const project=entry.project;root.navigate(function(){groupFolders.present(project)})}
                onManageGroup: {const project=entry.project,title=entry.title;root.navigate(function(){groupManager.present(project,title)})}
                onBindFolder: {
                    if (collapsed)
                        root.toggle(key);
                    folder.project = entry.project;
                    folder.open();
                }
                onMoveHere: {
                    if (collapsed)
                        root.toggle(key);
                    const project = entry.project, workspace = entry.workspace;
                    root.navigate(function () {
                        root.controller.moveToGroup(project, workspace);
                    });
                }
            }
        }
        // 管理菜单固定在底部，展开时不挤动项目和当前会话。
        RailLink {
            id: management
            visible: !root.fullNavigation
            Layout.fillWidth: true
            text: Design.UiText.get("管理")
            iconName: "team"
            checked: managementMenu.visible || [1, 2, 3].includes(root.activeSection)
            badgeCount: root.pendingCount
            onClicked: managementMenu.popup(management, 0, -managementMenu.height - 4)
            Design.ContextMenu {
                id: managementMenu
                width: management.width
                // 首次显示前菜单尚未完成布局，按四项固定高度向上定位。
                height: 4 * Design.Theme.metrics.menuItemHeight + topPadding + bottomPadding
                Design.ContextMenuItem {
                    text: Design.UiText.get("团队"); iconName: "team"
                    onTriggered: root.teamRequested(management)
                }
                Design.ContextMenuItem {
                    text: Design.UiText.get("流程"); iconName: "workflow"
                    onTriggered: root.templatesRequested()
                }
                Design.ContextMenuItem {
                    text: Design.UiText.get("连接"); iconName: "link"
                    onTriggered: root.connectionsRequested(management)
                }
                Design.ContextMenuItem {
                    text: Design.UiText.get("Skill 中心"); iconName: "files"
                    onTriggered: skillCenter.open()
                }
            }
        }
        RailLink {
            visible: !root.fullNavigation
            text: Design.UiText.get("通知")
            iconName: "bell"
            checked: root.activeSection === 4
            badgeCount: root.unread
            onClicked: root.inboxRequested()
        }
        RailLink {
            visible: root.height >= 406
            text: Design.UiText.get("插件")
            iconName: "plugin"
            onClicked: root.pluginsRequested()
        }
        RailLink {
            id: settings
            Layout.fillWidth: true
            text: Design.UiText.get("设置")
            iconName: "settings"
            onClicked: root.settingsRequested(settings)
        }
    }
}
