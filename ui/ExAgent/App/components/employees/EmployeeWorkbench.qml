pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import "ConversationTaskNavigation.js" as TaskNavigation
import "TeamOverview.js" as Overview
import ExAgent.App as Design
Control {
    id:root
    Design.SkillCenter { id:skillCenter; runtime:root.runtime; onApplied:root.refresh() }
    property bool notificationsOpen: false
    required property QtObject controller
    required property NotificationCenter notificationCenter
    readonly property var runtime:controller.teamRuntime
    signal notificationRequested(var entry)
    function receiveTeamDraft(team, project, text) {
        // 新团队还没有项目授权，组建草稿只交给团队自己的配置会话。
        const key = "1:" + team + ":"
        ChatImageDrafts.move("start:team:" + project, "start:" + key)
        teamConversation.startPane.save(key, text)
        if (teamStart.drafts["team:" + project] === text) teamStart.save("team:" + project, "")
        if (visible && projectId === project) {
            projectId = ""
            filterTeam(team)
        }
    }
    readonly property string teamGuide: Design.UiText.get("请逐项询问团队目标、岗位分工、模型和技能，每次只问一个问题。最后展示配置差异，等我确认后再应用。")
    signal configurationRequested(string team)
    signal executionRequested()
    signal agentsRequested(var anchor)
    signal botsRequested()
    signal supervisionRequested()
    signal projectRequested(string project)
    signal taskLocated(string task, var anchor)
    signal projectTaskRequested(string project,string workflow,string task)
    signal fileRequested(string path)
    signal imageRequested(var image)
    signal approvalRequested()
    signal workspaceRequested()
    property string memberId:""
    property string projectId:""
    property string teamId:""
    property string taskId:""
    property string pinnedTask:""
    property var employees:[]
    property var tasks:[]
    property var details:({})
    property string cursor:""
    property bool historyPaged:false
    property string historyScope:""
    property string failure:""
    property string historyError:""
    // 可见项目变少时，清掉早先分页合并的记录，不能让已移出的项目留在树或右栏。
    readonly property string projectScope: JSON.stringify([projectId, projects.map(p=>p.project).sort()])
    onProjectScopeChanged: {
        cursor=""
        historyScope=""
        historyError=""
        tasks=[]
        if (visible) scheduleRefresh()
    }
    function retryHistory() {
        cursor=""
        historyScope=""
        historyError=""
        loadTasks()
    }
    component DeliverableLink: AbstractButton {
        id:link
        implicitHeight:44
        hoverEnabled:true
        Accessible.name:text
        contentItem:RowLayout {
            spacing:10
            Design.Icon {name:"file";Layout.preferredWidth:16;Layout.preferredHeight:16;color:Design.Theme.secondary}
            Design.InterfaceLabel {Layout.fillWidth:true;text:link.text;textFormat:Text.PlainText;elide:Text.ElideMiddle;color:Design.Theme.text}
            Design.Icon {name:"right";Layout.preferredWidth:14;Layout.preferredHeight:14;color:Design.Theme.secondary}
        }
        leftPadding:12;rightPadding:12
        background:Rectangle {radius:Design.Theme.controlRadius;color:link.hovered?Design.Theme.sidebar:Design.Theme.background;border.color:link.visualFocus?Design.Theme.accent:Design.Theme.border}
        ToolTip.visible:hovered
        ToolTip.text:text
        ToolTip.delay:500
    }
    property int selectedFile:0
    property int section:0
    property int visitedMask:0
    onSectionChanged:if(visible)visitedMask|=1<<section
    property bool membersOpen:false
    property bool narrowWindow: false
    readonly property bool compact: narrowWindow || width < 900
    property bool participationOpen: false
    signal linkedProjectRequested(string project)
    readonly property var linkedProjects: teamId && !directory.error
        ? (Overview.build(directory.data,projects).find(t=>t.id===teamId)?.projects || [])
            .filter(p=>p.available && (!projectId || p.id===projectId)) : []
    function showMember(member) {
        if (!employees.some(e=>e.id===member)) return
        if (!filteredEmployees.some(e=>e.id===member)) search.clear()
        memberId=member
        workMode=0
        membersOpen=false
        // 宽窗选中员工即列出参与会话；窄窗保持正文，侧栏按需打开。
        // 隐藏分栏首次布局时宽度可能为零，按外层工作台决定默认内容。
        participationOpen = !root.compact
        // 前一员工收起侧栏后，显式选择另一员工仍应显示其参与记录。
        if (participationOpen && !employeeLayout.compact) employeeLayout.expanded = true
        const scope = root.projectId
        Qt.callLater(() => {
            // 仅响应明确的员工点击，切换项目、撤权和多任职时保留手动选择。
            if (!employeeConversation.visible || root.memberId !== member || root.projectId !== scope ||
                    root.workMode !== 0 || root.notificationsOpen || employeeConversation.needsSelection ||
                    employeeConversation.sessionId || employeeConversation.failure || employeeConversation.contexts.length !== 1)
                return
            const only = employeeConversation.contexts[0]
            if (only.binding && only.binding === employeeConversation.bindingId && !only.session)
                employeeConversation.choosePerson(only.binding, true)
        })
        employeeTree.reveal(member)
    }
    function showParticipation() {
        participationOpen=!participationOpen || !employeeLayout.contextVisible
        if (!employeeLayout.contextVisible) employeeLayout.toggle()
    }
    onWorkModeChanged: {
        participationOpen=false
        // 团队主会话不展示个人任务，返回员工页后再按当前权限读取。
        if (workMode === 3) {
            tasksPending=false; detailsPending=false
            tasks=[]; taskId=""; details=({}); cursor=""; historyScope=""; historyError=""
        } else {
            if (visible && workMode === 1) visitedMask |= 1 << section
            if (visible && memberId && !historyScope) scheduleTasks()
        }
    }
    onCompactChanged: if (!compact) membersOpen=false
    // 员工主会话与任务记录分开，进入参与记录不会改变员工归属。
    property int workMode:0
    readonly property bool hasConversation: !!controller.currentSessionId && !membersOpen &&
        (workMode === 0 ? employeeConversation.sessionId === controller.currentSessionId
                        : workMode === 3 && teamConversation.sessionId === controller.currentSessionId)
    readonly property bool conversationSelecting:employeeConversation.selecting || teamConversation.selecting
    readonly property var team:teamOptions.find(t=>t.id===teamId) || ({})
    // 用户已有的团队后缀保留原样，避免“研发团队 团队”这类重复标题。
    readonly property string teamTitle: {
        const name = (team.name || "").trim()
        if (!name) return Design.UiText.get("团队")
        return /团队|\bteam\b/i.test(name) ? name : Design.UiText.format("%1 团队",[name])
    }
    readonly property var employee:employees.find(e=>e.id===memberId) || ({})
    readonly property var record:details.task || ({})
    readonly property var conversationTasks:tasks.filter(t=>record.session?t.session===record.session&&t.project===record.project:t.id===taskId)
    readonly property var projects:controller.projects.rows.filter(p=>p.kind===ProjectNavigator.ProjectRow && p.project!=="inbox")
    readonly property var projectOptions:[{project:"",title:Design.UiText.get("全部项目")}].concat(projects)
    // 首次使用没有可筛选的对象，直接显示团队配置入口。出错时仍保留原有操作。
    readonly property bool emptyDirectory: teamOptions.length === 1 && !employees.length && workMode !== 3
    readonly property var teamOptions:[{id:"",name:Design.UiText.get("全部团队")}].concat(directory.data.teams || [])
    readonly property var filteredEmployees:employees.filter(e=>(e.name+" "+e.position+" "+e.teamName).toLowerCase().includes(search.text.trim().toLowerCase()))
    readonly property var directory: root.controller.directory
    function begin(directoryCurrent = false){
        // 先核对目录并选定团队，再读取一次对应的任务，避免先取全部团队后紧接着重查。
        if (!directoryCurrent) directory.reload()
        const teams=teamOptions.filter(t=>!!t.id)
        if(!teamId && teams.length===1)teamId=teams[0].id
        if(teamId){workMode=3;membersOpen=false}
        else membersOpen=true
        refresh(true)
    }
    function selectTeam(team) {
        search.clear()
        participationOpen=false
        teamId=team
        if (teamId) workMode=3
    }
    function filterTeam(team) {
        selectTeam(team)
        refresh()
        membersOpen=!teamId
    }
    function openEmployee(member,project,task){membersOpen=false;participationOpen=false;search.clear();projectId=project || "";teamId="";pinnedTask=task || "";memberId=member;workMode=task?1:0;refresh();if(visible && task && taskId===task)openTaskConversation()}
    // 切换团队会连带改变项目、员工和任务。上层同步刷新已覆盖的下层读取不再重复排队。
    property bool refreshPending: false
    property bool tasksPending: false
    property bool detailsPending: false
    function scheduleRefresh() { refreshPending = true; Qt.callLater(flushPending) }
    function scheduleTasks() { tasksPending = true; Qt.callLater(flushPending) }
    function scheduleDetails() { detailsPending = true; Qt.callLater(flushPending) }
    function flushPending() {
        if (refreshPending) refresh()
        else if (tasksPending && workMode !== 3) loadTasks()
        else if (detailsPending) readDetails()
    }
    function refresh(directoryCurrent = false){
        refreshPending = false
        tasksPending = false
        detailsPending = false
        if(!visible)return
        if (!directoryCurrent) directory.reload()
        const next=runtime.employeeOverview(projectId,teamId)
        if(JSON.stringify(next)!==JSON.stringify(employees))employees=next
        if(!employees.some(e=>e.id===memberId))memberId=employees.find(e=>e.active>0)?.id || employees[0]?.id || ""
        if (memberId && workMode !== 3) loadTasks()
        else {tasks=[];details=({});taskId=""}
    }
    function loadTasks(){
        tasksPending = false
        detailsPending = false
        if(!visible || !memberId)return
        const response=runtime.employeeTasks(memberId,projectId,"")
        historyError=response.error || ""
        if(response.error){failure=response.error;tasks=[];cursor="";taskId="";details=({});historyScope="";pinnedTask="";return}
        const key=memberId+":"+projectId,fresh=response.items || []
        if(key!==historyScope){tasks=fresh;cursor=response.next || "";historyPaged=false;historyScope=key}
        else {const merged=new Map(tasks.map(t=>[t.id,t]));for(const t of fresh)merged.set(t.id,t);const next=Array.from(merged.values()).sort((a,b)=>b.createdAt.localeCompare(a.createdAt) || b.id.localeCompare(a.id));if(JSON.stringify(tasks)!==JSON.stringify(next))tasks=next;if(!historyPaged)cursor=response.next || ""}
        failure=""
        if(response.current?.id && !tasks.some(t=>t.id===response.current.id))tasks=[response.current].concat(tasks)
        if(pinnedTask && !tasks.some(t=>t.id===pinnedTask)) {const linked=runtime.employeeTaskDetails(memberId,pinnedTask,"");if(linked.error || projectId && linked.task?.project!==projectId){failure=linked.error || Design.UiText.get("任务不属于当前项目");pinnedTask="";return}tasks=[linked.task].concat(tasks)}
        const preferred=pinnedTask && tasks.some(t=>t.id===pinnedTask)?pinnedTask:"";pinnedTask=""
        if(preferred)taskId=preferred
        else if(!tasks.some(t=>t.id===taskId))taskId=response.current?.id || tasks[0]?.id || ""
        readDetails()
    }
    function appendDocumentReference(reference, task, digest) {
        // 用户明确引用时才打开原任务会话，保留已有草稿且不自动发送。
        const current=runtime.employeeTaskDetails(memberId,task,"")
        if(current.error || !current.session || current.document?.digest!==digest || !current.document?.canQuote || !controller.projects.writable)return
        controller.selectSession(current.session)
        if(controller.currentSessionId!==current.session)return
        controller.draft=controller.draft+(controller.draft.length?"\n\n":"")+reference
        employeeReading.reading = false;root.projectRequested(current.task.project)
    }
    function openTaskConversation() {
        // 先重新读取员工授权与任务归属，再进入原会话；失败保留记录和草稿。
        if(!visible || !memberId || !taskId)return false
        const current=runtime.employeeTaskDetails(memberId,taskId,"")
        if(current.error || current.conversationError || !current.session){
            failure=current.error || current.conversationError || Design.UiText.get("原会话当前不可用")
            return false
        }
        controller.selectSession(current.session)
        if(controller.currentSessionId!==current.session){failure=Design.UiText.get("原会话当前不可用");return false}
        root.projectRequested(current.task.project)
        root.taskLocated(current.task.id, TaskNavigation.anchorFor(current))
        return true
    }
    function readDetails(){detailsPending=false;if(!visible || !memberId || !taskId){details=({});return}const next=runtime.employeeTaskDetails(memberId,taskId,"");if(JSON.stringify(next)!==JSON.stringify(details))details=next}
    function more(){const response=runtime.employeeTasks(memberId,projectId,cursor);if(response.error){historyError=response.error;failure=response.error;cursor="";historyScope="";return}const merged=new Map(tasks.map(t=>[t.id,t]));for(const t of response.items || [])merged.set(t.id,t);tasks=Array.from(merged.values()).sort((a,b)=>b.createdAt.localeCompare(a.createdAt) || b.id.localeCompare(a.id));cursor=response.next || "";historyPaged=true}
    onMemberIdChanged:{participationOpen=false;cursor="";taskId="";tasks=[];historyScope="";details=({});section=0;if(workMode!==3)workMode=0;scheduleTasks()}
    onProjectIdChanged:{participationOpen=false;cursor="";details=({});taskId="";tasks=[];historyScope="";scheduleRefresh()}
    onTeamIdChanged:{if(!teamId && workMode===3)workMode=0;scheduleRefresh()}
    onTaskIdChanged:{employeeReading.reading=false;selectedFile=0;section=0;visitedMask=visible && workMode===1?1:0;details=({});scheduleDetails()}
    onVisibleChanged: if (visible) {
        // 首次进团队页不实例化个人任务文档，打开任务后再加载当前分区。
        if (workMode === 1) visitedMask |= 1 << section
        scheduleRefresh()
    }
    Connections {target:root.controller.teamRuntime;function onChanged(){if(root.visible){root.scheduleRefresh();employeeTree.refreshExpanded()}}}
    Timer {interval:2000;repeat:true;running:root.visible && [1,2,3].includes(root.record.state);onTriggered:root.readDetails()}
    ColumnLayout {
        anchors.fill:parent;spacing:0
        Design.DialogAction {
            visible:root.emptyDirectory || (root.compact && !root.membersOpen)
            Layout.alignment:Qt.AlignRight
            text:Design.UiText.get("Skill 中心");quiet:true;onClicked:skillCenter.open()
        }
        Design.InterfaceLabel {id: employeeWarning;visible:(!!root.failure && !(root.participationOpen && employeeLayout.contextVisible && root.historyError)) || !!directory.error;Layout.fillWidth:true;text:Design.UiText.error(root.failure || directory.error);color:Design.Theme.warning;wrapMode:Text.Wrap}
        RowLayout {
            Layout.fillWidth:true;Layout.fillHeight:true;spacing:0
            Pane {
                visible:!root.emptyDirectory && (!root.compact || root.membersOpen);Layout.preferredWidth:232;Layout.fillWidth:root.compact;Layout.fillHeight:true;padding:12;verticalPadding:16
                background:Rectangle {color:Design.Theme.sidebar}
                contentItem:ColumnLayout {spacing:8
                RowLayout {
                    Layout.fillWidth:true
                    Design.InterfaceLabel {Layout.fillWidth:true;text:Design.UiText.get("数字员工");color:Design.Theme.text;font.pixelSize:Design.Theme.bodySize;font.weight:Font.Medium}
                    Design.DialogAction {
                        visible:root.compact && (!!root.employee.id || root.workMode === 3)
                        text:Design.UiText.get(root.workMode===3?"返回团队会话":"返回员工会话")
                        onClicked:root.membersOpen=false
                    }
                }
                Design.DialogSelect {
                    id:teamSelector
                    Layout.fillWidth:true
                    model:root.teamOptions;textRole:"name";valueRole:"id"
                    currentIndex:root.teamOptions.findIndex(t=>t.id===root.teamId)
                    Accessible.name:Design.UiText.get("选择团队")
                    onActivated:index=>root.filterTeam(root.teamOptions[index].id)
                }
                Design.DialogInput {id:search;visible: root.employees.length > 0 || !!text;Layout.fillWidth:true;leftPadding:32;placeholderText:Design.UiText.get("搜索数字员工");Design.Icon {x:10;anchors.verticalCenter:parent.verticalCenter;width:16;height:16;name:"search";color:Design.Theme.secondary}}
                Design.EmployeeList {
                    id:employeeTree
                    Layout.fillWidth:true;Layout.fillHeight:true
                    employees:root.filteredEmployees;projects:root.projects
                    selectedId:root.memberId;selectedTask:root.workMode===1?root.taskId:""
                    selectedConversation:root.workMode===1&&root.record.id?root.record.project+":"+(root.record.session||root.record.id):""
                    scopeKey:root.projectScope
                    loadConversations:(member,before)=>root.runtime.employeeTasks(member,root.projectId,before)
                    onSelected:member=>root.showMember(member)
                    onConversationSelected:(member,task)=>{root.memberId=member;root.pinnedTask=task;root.loadTasks();if(root.taskId!==task || root.failure)return;root.workMode=1;root.membersOpen=false;root.openTaskConversation()}
                }
                Design.DialogAction {
                    visible:root.workMode!==3 && !!root.employee.team && root.compact
                    text:Design.UiText.get("团队主会话");quiet:true
                    onClicked:root.filterTeam(root.employee.team)
                }
                RowLayout {
                    Design.DialogAction {text:Design.UiText.get("管理团队");quiet:true;onClicked:root.configurationRequested(root.teamId)}
                    Design.DialogAction {text:Design.UiText.get("Skill 中心");quiet:true;onClicked:skillCenter.open()}
                }
                }
            }
            Rectangle {visible:!root.compact && !root.emptyDirectory;Layout.fillHeight:true;implicitWidth:1;color:Design.Theme.border}
            ColumnLayout {
                visible:root.emptyDirectory || !root.compact || !root.membersOpen;Layout.maximumWidth:Infinity;Layout.fillWidth:true;Layout.fillHeight:true;spacing:0
                Design.DialogAction {visible:!root.emptyDirectory && root.compact && !root.employee.id && root.workMode!==3;quiet:true;text:Design.UiText.get("选择数字员工");onClicked:root.membersOpen=!root.membersOpen}
                Design.ConversationStart {
                    id: teamStart
                    visible: root.emptyDirectory || ((hasInput || importing) && !root.employee.id && root.workMode !== 3)
                    Layout.fillWidth: true
                    Layout.maximumWidth: Design.ChatPreferences.textWidth
                    Layout.alignment: Qt.AlignHCenter
                    Layout.leftMargin: 20
                    Layout.rightMargin: 20
                    Layout.fillHeight: true
                    scope: "team:" + root.projectId
                    title: Design.UiText.get("你想组建怎样的团队？")
                    hint: Design.UiText.get("例如，组建官网团队，设计、开发、测试各一人…")
                    guide: root.teamGuide
                    writable: root.controller.projects.writable
                    action: Design.UiText.get("创建团队")
                    namingEnabled: true
                    onNamed: name => {
                        // 首次只建立团队归属，不隐式授予项目或模型访问权限。
                        const project = root.projectId
                        const text = teamStart.draft
                        const id = directory.createId()
                        if (directory.put("teams", {id:id, name:name, organizationId:"local"}, directory.data.revision))
                            root.receiveTeamDraft(id, project, text)
                    }
                }
                Design.WorkbenchEmptyState {
                    visible: !teamStart.visible && !root.employee.id && root.workMode !== 3
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    iconName: "team"
                    prominent: root.emptyDirectory
                    heading: Design.UiText.get(root.emptyDirectory ? "创建第一个团队" : "还没有数字员工")
                    description: Design.UiText.get("创建团队成员后，在这里查看他的工作。")
                    actionText: root.compact || root.emptyDirectory ? Design.UiText.get("管理团队") : ""
                    onActionRequested: root.configurationRequested(root.teamId)
                }
                Design.ConversationHeaderTitle {
                    visible: !!root.employee.id || root.workMode === 3
                    Layout.fillWidth: true
                    subtitle: [Design.UiText.get("团队"), root.workMode === 3 ? "" : root.employee.teamName].filter(Boolean).join(" / ")
                    backLabel: root.workMode !== 3 && !!root.employee.team ? Design.UiText.get("返回团队会话") : ""
                    onBackRequested: root.filterTeam(root.employee.team)
                    title: root.workMode === 3 ? root.teamTitle : root.workMode === 0 ? root.employee.name || "" : (root.employee.name || "") + " · "
                        + Design.UiText.get(root.workMode === 0 ? "员工主会话" : root.workMode === 1 ? "参与会话" : "员工通知")
                    actions: [
                    Design.DialogAction {
                        visible: !teamLayout.contextVisible && root.workMode === 3 && !!teamConversation.sessionId && root.controller.messages.totalCount > 0 && root.width >= 520
                        quiet: true
                        text: Design.UiText.get("引导我配置")
                        enabled: teamConversation.inputReady && root.controller.projects.writable &&
                                 root.controller.currentSessionId === teamConversation.sessionId
                        onClicked: teamConversation.appendDraftReference(root.teamGuide)
                    },
                    Design.DialogAction {
                        visible:root.workMode!==3 && (root.workMode!==0 || !root.notificationsOpen)
                        text:Design.UiText.get(root.workMode!==0?"员工主会话":root.participationOpen && employeeLayout.contextVisible?"员工概况":"参与会话")
                        quiet:true
                        onClicked: {
                            if(root.workMode===0) root.showParticipation()
                            else root.workMode=0
                        }
                    },
                    Design.DialogAction {
                        visible:root.compact && root.width>=580
                        text:Design.UiText.get("查看员工")
                        onClicked:root.membersOpen=true
                    },
                    Design.IconButton {
                        visible:root.compact && root.width<580
                        iconName:"team";tooltip:Design.UiText.get("查看员工")
                        onClicked:root.membersOpen=true
                    },
                    Design.IconButton {visible:root.workMode!==3;iconName:"bell";tooltip:Design.UiText.get("员工通知");onClicked:root.workMode=2},
                    Design.InterfaceLabel {visible:root.workMode!==3 && employeeFeed.unreadCount>0;text:employeeFeed.unreadCount;color:Design.Theme.accent;font.pixelSize:Design.Theme.captionSize},
                    Design.IconButton {
                        visible: root.hasConversation
                        iconName: "folder"; tooltip: Design.UiText.get("查看工作区")
                        onClicked: root.workspaceRequested()
                    },
                    Design.IconButton {
                        visible: !root.notificationsOpen && (root.workMode === 0 || root.workMode === 3)
                        iconName: "sidebar"; iconSize: 20
                        tooltip: Design.UiText.get(root.workMode === 3 ? "团队动态" : root.participationOpen ? "参与会话" : "员工属性")
                        checkable: true
                        checked: root.workMode === 3 ? teamLayout.contextVisible : employeeLayout.contextVisible
                        onClicked: root.workMode === 3 ? teamLayout.toggle() : employeeLayout.toggle()
                    }
                    ]
                }
                Design.ConversationSplitView {
                    id:employeeLayout
                    contextEnabled: !root.notificationsOpen
                    expanded: true
                    property string pendingDraftFocus: ""
                    onContextClosed: {
                        const targetSession = pendingDraftFocus
                        pendingDraftFocus = ""
                        // 等抽屉完成焦点恢复，再将本次配置意见交回原会话输入框。
                        root.participationOpen=false
                        if (targetSession) Qt.callLater(() => employeeConversation.focusDraft(targetSession))
                    }
                    visible:!!root.employee.id && root.workMode===0
                    Layout.fillWidth:true;Layout.fillHeight:true
                    compactThreshold:root.compact ? 1132 : 868
                    Design.EmployeeConversationPane {
                        id:employeeConversation
                        speakerName:root.employee.name || ""
                        speakerPosition:root.employee.position || ""
                        composerHint:Design.UiText.get("调整 Skill、记忆或工作偏好…")
                        visible:true
                        anchors.fill:parent;anchors.margins:24
                        controller:root.controller;memberId:root.memberId;projectId:root.projectId
                        onFileRequested:path=>root.fileRequested(path)
                        onImageRequested:image=>root.imageRequested(image)
                        onApprovalRequested:root.approvalRequested()
                    }
                    // 属性和参与会话共用一个上下文区，切换时保留中间消息与输入焦点。
                    contextContent: [
                    Design.EmployeeParticipationPane {
                        visible:root.participationOpen
                        anchors.fill:parent;anchors.margins:16
                        records:root.tasks;projects:root.projects;hasMore:!!root.cursor
                        memberId:root.memberId
                        scope:root.projectId
                        position:root.employee.position || ""
                        loadError:root.historyError
                        onRetryRequested:root.retryHistory()
                        onMoreRequested:root.more()
                        onCloseRequested:employeeLayout.closeContext()
                        onSelected:task=>{
                            root.taskId=task
                            root.openTaskConversation()
                        }
                    },
                    Design.EmployeeDetailsPane {
                        runtime:root.runtime
                        visible:!root.participationOpen
                        anchors.fill:parent
                        employee:root.employee;context:employeeConversation.contexts.find(c=>c.binding===employeeConversation.bindingId)||({})
                        configurationReady:!!employeeConversation.sessionId && root.controller.currentSessionId===employeeConversation.sessionId && employeeConversation.inputReady && root.controller.projects.writable
                        onConfigurationRequested:{
                            const appended=employeeConversation.appendDraftReference(Design.UiText.get("请列出当前员工的技能与本上下文可见记忆，先讨论变更并预览，确认后再应用。"))
                            if(appended && employeeLayout.compact) {
                                employeeLayout.pendingDraftFocus = employeeConversation.sessionId
                                employeeLayout.closeContext()
                            }
                        }
                        onCloseRequested:employeeLayout.closeContext()
                    }]
                }
                Design.ConversationSplitView {
                    id:teamLayout
                    contextEnabled: !root.notificationsOpen
                    expanded: true
                    property string pendingDraftFocus: ""
                    onContextClosed: {
                        const targetSession=pendingDraftFocus
                        pendingDraftFocus=""
                        if(targetSession)Qt.callLater(()=>teamConversation.focusDraft(targetSession))
                    }
                    visible:root.workMode===3
                    Layout.fillWidth:true;Layout.fillHeight:true
                    compactThreshold:root.compact ? 1132 : 868
                    Design.ConfigurationConversationPane {
                        id:teamConversation
                        foldRecipients: true
                        guidePrompt: root.teamGuide
                        teamSetupAvailable: true
                        onTeamRequested: root.configurationRequested(root.teamId)
                        speakerName:Design.UiText.get("团队协调员")
                        composerHint:Design.UiText.get("描述如何组织团队，或分派工作…")
                        anchors.fill:parent;anchors.margins:24
                        controller:root.controller;kind:1;ownerId:root.teamId;projectId:root.projectId
                        onFileRequested:path=>root.fileRequested(path)
                        onImageRequested:image=>root.imageRequested(image)
                        onApprovalRequested:root.approvalRequested()
                    }
                    contextContent: Design.TeamConversationDetails {
                        anchors.fill:parent
                        employees:root.employees
                        projects:root.linkedProjects
                        onProjectRequested:project=>root.linkedProjectRequested(project)
                        configurationReady:!!teamConversation.sessionId && root.controller.currentSessionId===teamConversation.sessionId && teamConversation.inputReady && root.controller.projects.writable
                        onSelected:member=>root.showMember(member)
                        onConfigurationRequested:{
                            // 配置入口只准备意见，发送、方案预览与应用仍由当前会话处理。
                            const appended=teamConversation.appendDraftReference(root.teamGuide)
                            if(appended && teamLayout.compact){teamLayout.pendingDraftFocus=teamConversation.sessionId;teamLayout.closeContext()}
                        }
                        onCloseRequested:teamLayout.closeContext()
                    }
                }
                Design.NotificationFeed {
                    id:employeeFeed
                    visible:!!root.employee.id && root.workMode===2
                    Layout.fillWidth:true;Layout.fillHeight:true
                    controller:root.controller;center:root.notificationCenter
                    memberId:root.memberId;projectId:root.projectId;writable:root.controller.projects.writable
                    onVisit:entry=>root.notificationRequested(entry)
                }
                RowLayout {
                    visible:!!root.employee.id && root.workMode===1;Layout.fillWidth:true;Layout.leftMargin:16;Layout.rightMargin:16
                    Design.InterfaceLabel {visible:root.section===0;text:Design.UiText.get("任务会话");color:Design.Theme.text;font.weight:Font.Medium}
                    Design.DialogAction {visible:root.section!==0;quiet:true;text:Design.UiText.get("返回任务会话");onClicked:root.section=0}
                    Item {Layout.fillWidth:true}
                    // 完整对话复用既有虚拟列表与输入法路径，不复制聊天渲染实现。
                    Design.DialogAction { text:Design.UiText.get("对话");enabled:!!root.details.session;onClicked:{root.openTaskConversation()} }
                    Design.DialogAction {id:moreButton;text:"…";quiet:true;Accessible.name:Design.UiText.get("更多操作");onClicked:employeeMenu.popup(moreButton,0,moreButton.height)}
                    Design.DialogAction {visible:!!root.record.id;text:Design.UiText.get("项目看板");quiet:true;onClicked:root.projectTaskRequested(root.record.project,root.record.workflow,root.record.id)}
                }
                Design.DialogSelect {visible:root.workMode===1 && !!root.employee.id && root.conversationTasks.length>1;Layout.fillWidth:true;model:root.conversationTasks;textRole:"title";valueRole:"id";currentIndex:root.conversationTasks.findIndex(t=>t.id===root.taskId);Accessible.name:Design.UiText.get("会话内任务");onActivated:index=>{root.taskId=root.conversationTasks[index].id;root.section=0;root.openTaskConversation()}}
                Rectangle {visible:root.workMode===1;Layout.fillWidth:true;implicitHeight:1;color:Design.Theme.border}
                Design.InterfaceLabel {visible:root.workMode===1 && !!root.employee.id && !root.tasks.length;Layout.fillWidth:true;text:Design.UiText.get("暂无工作记录");color:Design.Theme.secondary}
                Design.InterfaceLabel {visible:root.workMode===1 && !!root.record.id && root.section===0;Layout.fillWidth:true;text:(root.record.state>=4?Design.UiText.get("最近工作")+" · ":"")+Design.UiText.get(root.record.verification===3?"验证证据不足":root.record.rework===1?"需返工":["待开始","排队中","正在启动","执行中","已完成","失败","已取消","结果待核对","已阻塞"][root.record.state] || "");color:[5,7,8].includes(root.record.state)?Design.Theme.danger:Design.Theme.secondary}
                Design.ConversationReadingArea {
                    id: employeeReading
                    visible:root.workMode===1
                    onVisibleChanged: if (!visible) reading = false
                    // 阅读区沿用会话留白，避免文档和空状态紧贴分隔线。
                    Layout.leftMargin:16;Layout.rightMargin:16;Layout.topMargin:12;Layout.bottomMargin:16
                    Layout.fillWidth:true;Layout.fillHeight:true
                    Design.ContentTransitionLoader {
                        anchors.fill:parent;asynchronous:true;active:(root.visitedMask&1)!==0;visible:root.section===0 && !!root.record.id
                        sourceComponent:Component {Design.NodeDiscussionPane {externalWarning: employeeWarning.visible ? employeeWarning.text : "";controller:root.controller;memberId:root.memberId;taskId:root.taskId;details:root.details;section:2;compact:true
                            onReloadRequested: { root.readDetails(); reload() }
                            trailingContent: Component {
                                ColumnLayout {
                                    spacing:8
                                    Repeater {
                                        model:{const revision=root.controller.teamRuntime.data.revision;return root.controller.teamRuntime.taskParticipationRequests(root.taskId).filter(r=>r.kind>=4)}
                                        delegate:Design.HumanParticipationCard {
                                            required property var modelData
                                            Layout.fillWidth:true;request:modelData;runtime:root.controller.teamRuntime;actionable:true
                                            onParticipateRequested:{const result=runtime.openParticipationNotice(modelData.id);if(!result.error)root.projectRequested(root.record.project)}
                                        }
                                    }
                                    Design.InterfaceLabel {visible:!!root.details.document?.source || !!root.details.files?.length;text:Design.UiText.get("任务成果");color:Design.Theme.secondary;font.pixelSize:Design.Theme.captionSize}
                                    DeliverableLink {visible:!!root.details.document?.source;Layout.fillWidth:true;text:root.details.document?.title || Design.UiText.get("阅读成果");onClicked:employeeReading.reading = true}
                                    Repeater {
                                        model:root.details.files || []
                                        delegate:DeliverableLink {
                                            required property int index
                                            required property var modelData
                                            Layout.fillWidth:true;text:modelData.file
                                            onClicked:{root.selectedFile=index;root.section=2;Qt.callLater(()=>{if(taskFiles.item)taskFiles.item.selectFile(index)})}
                                        }
                                    }
                                }
                            }
                            onExecutionRequested:{if(root.details.session){root.openTaskConversation()}}}}
                    }
                    Design.ContentTransitionLoader {
                        anchors.fill:parent;asynchronous:true;active:(root.visitedMask&2)!==0;visible:root.section===1
                        sourceComponent:Component {Design.EmployeeTaskHistory {records:root.tasks;projects:root.projects;selectedId:root.taskId;hasMore:!!root.cursor;onSelected:task=>{root.taskId=task;root.section=0;root.openTaskConversation()};onMoreRequested:root.more()}}
                    }
                    Design.ContentTransitionLoader {
                        id:taskFiles
                        anchors.fill:parent;asynchronous:true;active:(root.visitedMask&4)!==0;visible:root.section===2
                        onLoaded:if(item)item.selectFile(root.selectedFile)
                        sourceComponent:Component {Design.NodeFilesPane {controller:root.controller;taskId:root.taskId;files:root.details.files || []}}
                    }
                    Design.ContentTransitionLoader {
                        anchors.fill:parent;asynchronous:true;active:(root.visitedMask&8)!==0;visible:root.section===3
                        sourceComponent: Component {
                            Design.NodeDiscussionPane {
                                externalWarning: employeeWarning.visible ? employeeWarning.text : ""
                                controller: root.controller
                                memberId: root.memberId
                                taskId: root.taskId
                                details: root.details
                                section: 1
                                compact: false
                                onReloadRequested: { root.readDetails(); reload() }
                                onExecutionRequested: if (root.details.session) root.openTaskConversation()
                            }
                        }
                    }
                    reader: Loader {
                        anchors.fill: parent
                        active: employeeReading.reading
                        sourceComponent: Pane {
                            padding: 24
                            background: Rectangle { color: Design.Theme.sidebar }
                            contentItem: Design.EmployeeDocumentReader {
                                controller: root.controller
                                memberId: root.memberId
                                id: employeeReader
                                sourceTaskId: root.taskId
                                validateAction: (task, digest) => employeeReader.accessCurrent()
                                Timer {
                                    interval: 2000; repeat: true; running: employeeReader.visible
                                    onTriggered: if (!employeeReader.accessCurrent()) employeeReading.reading = false
                                }
                                canQuote: root.controller.projects.writable && !!root.details.session
                                canResize: employeeReading.canResize
                                expanded: employeeReading.expanded
                                closable: true
                                onCloseRequested: employeeReading.reading = false
                                onResizeRequested: employeeReading.expanded = !employeeReading.expanded
                                onQuoteRequested: (reference, task, digest) => root.appendDocumentReference(reference, task, digest)
                                onExecutionRequested: task => { employeeReading.reading = false; root.taskId = task; root.section = 0 }
                            }
                        }
                    }
                }
            }
        }
    }
    Design.ContextMenu {
        id:employeeMenu
        Design.ContextMenuItem {text:Design.UiText.get("发起人工参与");enabled:!!root.taskId && [3,4].includes(root.record.state);onTriggered:informationDialog.open()}
        Design.ContextMenuItem {text:Design.UiText.get("工作历史");onTriggered:root.section=1}
        Design.ContextMenuItem {text:Design.UiText.get("阅读成果");enabled:!!root.details.document?.id;onTriggered:employeeReading.reading = true}
        Design.ContextMenuItem {text:Design.UiText.get("完整会话");enabled:!!root.details.session;onTriggered:{root.openTaskConversation()}}
    }
    Design.InformationRequestDialog {
        id:informationDialog;controller:root.controller;task:root.details.task || ({})
        onOpenedRequest:root.projectRequested(root.record.project)
    }

}
