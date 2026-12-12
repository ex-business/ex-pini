pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "ConversationTaskNavigation.js" as TaskNavigation

// 只组织原会话的关联入口，不创建会话、改写执行状态或猜测历史验收来源。
ColumnLayout {
    id: root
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
        if (request.kind === 2) return (runtimeData.requirementFlows || []).find(f => f.id === request.flow) || ({})
        if (!task.id) return ({})
        return (runtimeData.requirementFlows || []).find(f => (f.planning || []).includes(task.workflow)
            || (f.jobs || []).some(j => (j.attempts || []).includes(task.workflow))
            || (f.acceptance || []).some(a => a.workflow === task.workflow)) || ({})
    }
    readonly property var requirement: (runtimeData.requirements || []).find(r => r.id === flow.requirement && r.project === controller.currentProjectId) || ({})
    readonly property bool available: request.kind === 2 || !!task.id
    readonly property string heading: request.kind === 2 ? Design.UiText.get("整体验收") : task.title || controller.sessionTitle
    signal requirementRequested(string project, string requirement)
    signal executionRequested(string project, string workflow, string task)
    signal commentPrepared()
    signal conversationRequested(string session, string task)
    function selectTask(id) { selectedSessionId = controller.currentSessionId; selectedTaskId = id; refreshTask() }
    function openConversation(workflow, taskId) {
        const target = TaskNavigation.resolve(runtime, controller.currentProjectId, workflow, taskId)
        failure = target.error || ""
        if (!failure) conversationRequested(target.session, target.task)
    }
    spacing: 12

    function refreshTask() {
        if (!active || !controller.currentSessionId || request.kind === 2) { task = ({}); return }
        const bindings = (runtimeData.bindings || []).filter(b => b.session === controller.currentSessionId && b.project === controller.currentProjectId)
        const ids = new Set(bindings.map(b => b.id))
        let candidate = null
        for (const row of runtimeData.tasks || []) {
            if (row.project !== controller.currentProjectId || !ids.has(row.binding)) continue
            if (row.id === selectedTaskId) { candidate = row; break }
            if (!candidate || row.createdAt > candidate.createdAt) candidate = row
        }
        if (!candidate) { task = ({}); return }
        // 只使用已授权的员工上下文展示任务信息；权限变化后隐藏关联区，不扩大原导航权限。
        const owners = runtime.employeeNotificationContexts()
        const owner = owners[controller.currentSessionId + "/" + (candidate.run || "")] || ({})
        const readable = owner.member && runtime.employeeConversationContexts(owner.member, controller.currentProjectId).some(c => c.binding === candidate.binding)
        const next = readable ? candidate : ({})
        if (JSON.stringify(task) !== JSON.stringify(next)) task = next
    }
    onActiveChanged: refreshTask()
    onRequestChanged: refreshTask()
    Component.onCompleted: refreshTask()
    Connections {
        target: root.controller
        function onSessionChanged() {
            // 保存草稿也会发送 sessionChanged；仅真实切换会话才清除用户选定的任务。
            if (root.selectedSessionId !== root.controller.currentSessionId) {
                root.selectedSessionId = root.controller.currentSessionId
                root.selectedTaskId = ""
                root.failure = ""
            }
            root.refreshTask()
        }
    }
    Connections { target: root.runtime; function onChanged() { root.refreshTask() } }
    Timer { interval: 2000; running: root.active; repeat: true; onTriggered: root.refreshTask() }
    Label { visible: !!root.failure; Layout.fillWidth: true; text: Design.UiText.error(root.failure); wrapMode: Text.Wrap; color: Design.Theme.warning }

    Design.ConversationRelatedItem {
        Layout.fillWidth: true
        visible: !!root.requirement.id
        text: Design.UiText.get("需求与计划")
        caption: "v" + (root.flow.revision || 1) + " · " + Design.UiText.get("查看主会话")
        onClicked: root.requirementRequested(root.requirement.project, root.requirement.id)
    }
    Repeater {
        // 审核显式列出计划轮次，不以最新审核冒充本次验收的冻结资料。
        model: root.request.kind === 2 && root.requirement.id ? root.flow.planning || [] : []
        delegate: Design.ConversationRelatedItem {
            required property string modelData
            required property int index
            Layout.fillWidth: true
            text: Design.UiText.get("计划审核")
            caption: Design.UiText.get("执行批次") + " · " + (index + 1)
            onClicked: root.openConversation(modelData, "")
        }
    }
    Design.RequirementRelatedConversations {
        Layout.fillWidth: true
        visible: root.request.kind !== 2 && !!root.requirement.id
        runtime: root.runtime
        projectId: root.controller.currentProjectId
        requirementId: root.requirement.id || ""
        revision: root.flow.revision || 0
        selectedTaskId: root.task.id || ""
        onExecutionRequested: (workflow, task) => root.executionRequested(root.controller.currentProjectId, workflow, task)
        onConversationRequested: (session, task) => root.conversationRequested(session, task)
    }
    Design.ConversationRelatedItem {
        Layout.fillWidth: true
        visible: root.request.kind !== 2 && !root.requirement.id && !!root.task.id
        text: root.heading
        caption: Design.UiText.get("当前会话")
        highlighted: true
        onClicked: root.executionRequested(root.controller.currentProjectId, root.task.workflow, root.task.id)
    }
    Design.AcceptanceConversationContext {
        Layout.fillWidth: true
        visible: root.request.kind === 2
        controller: root.controller
        request: root.request
        useConversationNavigation: true
        onConversationRequested: workflow => root.openConversation(workflow, "")
        onCommentPrepared: root.commentPrepared()
    }
}
