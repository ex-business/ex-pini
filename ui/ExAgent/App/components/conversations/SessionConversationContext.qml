pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "ConversationTaskNavigation.js" as TaskNavigation
import "RequirementConversationPresentation.js" as Presentation

// 只组织原会话的关联入口，不创建会话、改写执行状态或猜测历史验收来源。
ColumnLayout {
    id: root
    required property var openParticipation
    required property var controller
    required property var request
    property bool active: true
    property var task: ({})
    property string selectedTaskId: ""
    property string selectedSessionId: ""
    property string failure: ""
    readonly property var runtime: controller.teamRuntime
    readonly property var runtimeData: runtime.data
    readonly property var flow: {
        if (request.kind === 1 || request.kind === 2) return (runtimeData.requirementFlows || []).find(f => f.id === request.flow) || ({})
        if (!task.id) return ({})
        const flow = (runtimeData.requirementFlows || []).find(f => (f.planning || []).includes(task.workflow)
            || (f.jobs || []).some(j => (j.attempts || []).includes(task.workflow))
            || (f.acceptance || []).some(a => a.workflow === task.workflow))
        if (flow) return flow
        // 手动关联的任务也能返回主会话，只从显式归属确定需求和修订。
        const project = controller.currentProjectId
        const record = (runtimeData.projectTasks || []).find(t => t.project === project
            && t.requirement && t.requirementVersion && t.workflows?.includes(task.workflow))
        if (!record) return {}
        return (runtimeData.requirementFlows || []).find(f => f.requirement === record.requirement
            && f.revision === record.requirementVersion)
            || { requirement: record.requirement, revision: record.requirementVersion }
    }
    readonly property var requirement: (runtimeData.requirements || []).find(r => r.id === flow.requirement && r.project === controller.currentProjectId) || ({})
    readonly property bool available: request.kind === 2 || (request.kind === 1 && !!requirement.id) || !!task.id
    readonly property string heading: request.kind === 2 ? Design.UiText.get("整体验收")
        : request.id ? Design.UiText.get(request.title || "") : task.title || controller.sessionTitle
    signal requirementRequested(string project, string requirement)
    signal reportRequested()
    signal commentPrepared()
    signal conversationRequested(string session, string task, var anchor)
    function selectTask(id) { selectedSessionId = controller.currentSessionId; selectedTaskId = id; refreshTask() }
    function openConversation(workflow, taskId) {
        const target = TaskNavigation.resolve(runtime, controller.currentProjectId, workflow, taskId)
        failure = target.error || ""
        if (!failure) conversationRequested(target.session, target.task, target.anchor)
    }
    spacing: 8
    readonly property int latestRevision: requirement.versions?.slice(-1)[0]?.revision || 0
    readonly property var flowDetails: {
        const revision = runtimeData.revision
        return visible && flow.id ? runtime.requirementConversationDetails(flow.id) : {}
    }
    readonly property var reviews: {
        if (!visible || request.kind !== 2 || !requirement.id) return []
        const lookup = Presentation.index(runtimeData, controller.currentProjectId)
        return (flow.planning || []).map(workflow => Presentation.stage(lookup, workflow, "review") || {})
    }

    // 切换时先更新目标，合并可见性、选中项和宿主通知产生的重复查询。失权通知仍立即核验。
    property bool refreshPending: false
    function flushRefresh() {
        if (refreshPending) refreshTask()
    }
    function scheduleRefresh() {
        if (selectedSessionId !== controller.currentSessionId) {
            selectedSessionId = controller.currentSessionId
            selectedTaskId = ""
            failure = ""
            // 参与请求和会话通知到达顺序不固定，直接替换授权结果，不先收起再展开分栏。
            refreshTask()
            return
        }
        if (!active || request.kind === 2) task = ({})
        refreshPending = active
        if (active) Qt.callLater(flushRefresh)
    }
    function refreshTask() {
        refreshPending = false
        if (!active) { task = ({}); return }
        // 桌面副本读取属性要往返宿主，每次刷新只取一次会话和项目，避免逐任务重复跨进程读取。
        const session = controller.currentSessionId
        const project = controller.currentProjectId
        if (controller.previewMode || !session || request.kind === 2) { task = ({}); return }
        const bindings = (runtimeData.bindings || []).filter(b => b.session === session && b.project === project)
        const ids = new Set(bindings.map(b => b.id))
        let candidate = null
        for (const row of runtimeData.tasks || []) {
            if (row.project !== project || !ids.has(row.binding)) continue
            if (row.id === selectedTaskId) { candidate = row; break }
            if (!candidate || row.createdAt > candidate.createdAt) candidate = row
        }
        if (!candidate) { task = ({}); return }
        // 只使用已授权的员工上下文展示任务信息；权限变化后隐藏关联区，不扩大原导航权限。
        if (typeof runtime.taskSessionReadable === "function") {
            const next = runtime.taskSessionReadable(session, project, candidate.id) ? candidate : ({})
            if (JSON.stringify(task) !== JSON.stringify(next)) task = next
            return
        }
        // 兼容旧宿主，不能因缺少新方法放宽任职核对。
        const owners = runtime.employeeNotificationContexts()
        const owner = owners[session + "/" + (candidate.run || "")] || ({})
        const readable = owner.member && runtime.employeeConversationContexts(owner.member, project).some(c => c.binding === candidate.binding)
        const next = readable ? candidate : ({})
        if (JSON.stringify(task) !== JSON.stringify(next)) task = next
    }
    onActiveChanged: scheduleRefresh()
    onRequestChanged: scheduleRefresh()
    Component.onCompleted: scheduleRefresh()
    Connections {
        target: root.controller
        function onSessionChanged() {
            // 保存草稿也会发送 sessionChanged；仅真实切换会话才清除用户选定的任务。
            root.scheduleRefresh()
        }
    }
    Connections { target: root.runtime; function onChanged() { root.refreshTask() } }
    Timer { interval: 2000; running: root.active; repeat: true; onTriggered: root.refreshTask() }
    Design.InterfaceLabel { visible: !!root.failure; Layout.fillWidth: true; text: Design.UiText.error(root.failure); wrapMode: Text.Wrap; color: Design.Theme.warning }

    Design.ConversationRelatedItem {
        Layout.fillWidth: true
        visible: !!root.requirement.id
        text: Design.UiText.get("需求与计划")
        // 主会话始终打开最新修订，历史任务的进度不能标在新修订上。
        caption: root.latestRevision === root.flow.revision
                 ? Presentation.mainCaption(root.flowDetails, root.latestRevision, key => Design.UiText.get(key))
                 : Design.UiText.get("查看主会话") + " · v" + root.latestRevision
        onClicked: root.requirementRequested(root.requirement.project, root.requirement.id)
    }
    Repeater {
        // 审核显式列出计划轮次，不以最新审核冒充本次验收的冻结资料。
        model: root.reviews
        delegate: Design.ConversationRelatedItem {
            required property var modelData
            required property int index
            Layout.fillWidth: true
            text: Design.UiText.get("计划审核")
            caption: Presentation.join([Design.UiText.get("执行批次") + " " + (index + 1),
                modelData.id ? Presentation.caption(modelData, root.flowDetails, key => Design.UiText.get(key))
                             : Design.UiText.get("原会话当前不可用")])
            enabled: !!modelData.run
            onClicked: root.openConversation(modelData.workflow, modelData.id)
        }
    }
    Design.RequirementRelatedConversations {
        openParticipation: root.openParticipation
        Layout.fillWidth: true
        visible: root.request.kind !== 2 && !!root.requirement.id
        runtime: root.runtime
        projectId: root.controller.currentProjectId
        requirementId: root.requirement.id || ""
        revision: root.flow.revision || 0
        parentDetails: root.flowDetails
        selectedTaskId: root.task.id || ""
        onConversationRequested: (session, task, anchor) => root.conversationRequested(session, task, anchor)
    }
    Design.ConversationRelatedItem {
        Layout.fillWidth: true
        visible: root.request.kind !== 2 && !root.requirement.id && !!root.task.id
        text: root.heading
        caption: Design.UiText.get("当前会话")
        highlighted: true
        onClicked: root.openConversation(root.task.workflow, root.task.id)
    }
    Design.AcceptanceConversationContext {
        Layout.fillWidth: true
        visible: root.request.kind === 2
        controller: root.controller
        request: root.request
        useConversationNavigation: true
        onConversationRequested: workflow => root.openConversation(workflow, "")
        onReportRequested: root.reportRequested()
        onCommentPrepared: root.commentPrepared()
    }
}
