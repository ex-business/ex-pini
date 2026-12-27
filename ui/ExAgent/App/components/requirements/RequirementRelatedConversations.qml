pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "RequirementConversationPresentation.js" as Presentation
import "ConversationTaskNavigation.js" as TaskNavigation

ColumnLayout {
    id: root
    required property var runtime
    property string projectId: ""
    property string requirementId: ""
    property int revision: 0
    property string selectedTaskId: ""
    property bool mainConversation: false
    property bool assignments: false
    property var parentDetails: null
    property bool showPlan: !mainConversation
    property string failure: ""
    onRequirementIdChanged: failure = ""
    onRevisionChanged: failure = ""
    onSelectedTaskIdChanged: failure = ""
    readonly property var runtimeData: runtime.data
    readonly property bool validParent: !!projectId && !!requirementId && revision > 0 &&
        (runtimeData.requirements || []).some(r => r.id === requirementId && r.project === projectId)
    readonly property var details: {
        if (!visible || !validParent) return {}
        // 子会话已经为主会话标题读取本修订摘要，复用同一份结果。
        if (parentDetails?.requirement === requirementId && parentDetails.revision === revision) return parentDetails
        const flow = (runtimeData.requirementFlows || []).find(f =>
            f.requirement === requirementId && f.revision === revision)
        return flow ? runtime.requirementConversationDetails(flow.id) : {}
    }
    // 仅在拆解完成、正式任务尚未生成的短暂阶段读取标题。撤权后不沿用旧预览。
    property var plannedTitles: []
    function refreshPlan() {
        const next = visible && Presentation.previewAvailable(details) ? runtime.requirementPlanTitles(details.id) : []
        if (JSON.stringify(next) !== JSON.stringify(plannedTitles)) plannedTitles = next
    }
    onDetailsChanged: refreshPlan()
    Timer {
        interval: 2000
        running: root.visible && Presentation.previewAvailable(root.details)
        repeat: true
        onTriggered: root.refreshPlan()
    }
    readonly property var employeeNames: {
        if (!visible || !validParent || (!details.id && !runtimeData.projectTasks?.length)) return new Map()
        // 按修订集中获取一次员工目录，不在每个按钮里重复加载历史记录。
        const names = new Map()
        for (const member of runtime.employeeOverview(projectId, "")) names.set(member.id, member.name)
        return names
    }
    readonly property var items: {
        if (!visible || !validParent) return []
        return Presentation.rows(runtimeData, projectId, requirementId, revision, details, plannedTitles,
                                 employeeNames, selectedTaskId, showPlan, key => Design.UiText.get(key), assignments)
    }
    required property var openParticipation
    signal mainRequested()
    signal conversationRequested(string session, string task, var anchor)

    function openConversation(row) {
        if (!row.linked) return
        // 已有人工验收沿用原请求授权，其他入口固定指向副标题对应的具体步骤。
        const request = row.acceptance ? runtime.humanParticipation(row.task) : {}
        // 失去人工请求读取权限时显示原错误，不能换成员工执行会话。
        if (request.error) { failure = request.error; return }
        const target = request.id ? openParticipation(row.task)
                             : TaskNavigation.resolve(runtime, projectId, row.workflow, row.task)
        failure = target.error || (target.session ? "" : "原会话当前不可用")
        if (!failure && !request.id) conversationRequested(target.session, target.task, target.anchor || null)
    }
    spacing: 8
    Design.InterfaceLabel {
        visible: !!root.failure
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        text: Design.UiText.error(root.failure)
        color: Design.Theme.warning
    }
    Design.ConversationRelatedItem {
        Layout.fillWidth: true
        visible: root.mainConversation && !root.assignments
        highlighted: true
        text: Design.UiText.get("需求与计划")
        caption: Presentation.mainCaption(root.details, root.revision, key => Design.UiText.get(key))
        onClicked: root.mainRequested()
    }
    Repeater {
        model: root.items
        delegate: Design.ConversationRelatedItem {
            required property var modelData
            Layout.fillWidth: true
            staff: root.assignments && !!modelData.person
            text: staff ? modelData.person : modelData.title
            caption: staff ? modelData.title + " · " + modelData.status : modelData.subtitle
            highlighted: modelData.current
            emphasized: modelData.emphasized
            enabled: modelData.linked
            onClicked: root.openConversation(modelData)
        }
    }
    Design.FlowHealth {
        visible: root.mainConversation && !!root.details.id
        Layout.fillWidth: true
        runtime: root.runtime
        flow: root.details
    }
    Design.InterfaceLabel {
        visible: !root.items.length
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        text: Design.UiText.get(root.validParent ? "尚无关联任务" : "需求明确后，审核、任务与验收会话会在这里关联。")
        color: Design.Theme.secondary
        font.pixelSize: Design.Theme.captionSize
    }
}
