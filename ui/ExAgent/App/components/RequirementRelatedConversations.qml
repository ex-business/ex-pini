pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "TeamWorkflowPresentation.js" as Presentation
import "ConversationTaskNavigation.js" as TaskNavigation

// 关联入口来自真实执行记录；只显示当前需求修订，不将旧轮次冒充当前审核。
ColumnLayout {
    id: root
    required property var runtime
    property string projectId: ""
    property string requirementId: ""
    property int revision: 0
    property string selectedTaskId: ""
    property string failure: ""
    onRequirementIdChanged:failure=""
    onRevisionChanged:failure=""
    readonly property var runtimeData: runtime.data
    readonly property bool validParent: (runtimeData.requirements || []).some(r => r.id === requirementId && r.project === projectId)
    readonly property var flow: validParent ? (runtimeData.requirementFlows || []).find(f =>
        f.requirement === requirementId && f.revision === revision) || ({}) : ({})
    readonly property var details: {
        const changedRevision = runtimeData.revision
        return flow.id ? runtime.requirementFlowDetails(flow.id) : ({})
    }
    readonly property var stages: details.stages || []
    readonly property var tasks: (runtimeData.projectTasks || []).filter(t => t.project === projectId
        && t.requirement === requirementId && t.requirementVersion === revision)
    readonly property var stageNames: ["需求分析", "任务分解", "需求与计划评审", "整体验收"]
    signal executionRequested(string workflow, string task)
    signal conversationRequested(string session, string task)
    function openConversation(workflow, task) {
        const target = TaskNavigation.resolve(runtime, projectId, workflow, task)
        failure = target.error || ""
        if (!failure) conversationRequested(target.session, target.task)
    }
    spacing: 12
    Label {visible:!!root.failure;Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.error(root.failure);color:Design.Theme.warning}
    Repeater {
        model: root.stages
        delegate: Design.ConversationRelatedItem {
            required property var modelData
            required property int index
            visible: !!modelData.id
            Layout.fillWidth: true
            text: Design.UiText.get(root.stageNames[index] || "查看阶段执行")
            caption: Design.UiText.get(Presentation.taskState(modelData.state))
            highlighted: modelData.id === root.selectedTaskId
            enabled: !!modelData.workflow
            onClicked: {
                // 已有验收请求直接进入人工意见会话；尚在执行时仍打开真实阶段。
                if(index===3 && root.runtime.humanParticipation(modelData.id).id){
                    const result=root.runtime.openHumanParticipation(modelData.id)
                    root.failure=result.error || ""
                    // 人工验收同样通知宿主收起窄窗抽屉；后端仍负责原请求授权和会话选择。
                    if(!root.failure && result.session)root.conversationRequested(result.session, "")
                }
                else root.openConversation(modelData.workflow, modelData.id)
            }
        }
    }
    Rectangle { visible: root.tasks.length > 0 && root.stages.some(s => !!s.id); Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
    Repeater {
        model: root.tasks
        delegate: Design.ConversationRelatedItem {
            required property var modelData
            Layout.fillWidth: true
            text: modelData.name
            caption: Design.UiText.get("任务会话")
            highlighted: (root.runtimeData.tasks || []).some(t => t.id === root.selectedTaskId && t.workflow === modelData.current)
            enabled: !!modelData.current
            onClicked: root.openConversation(modelData.current, "")
        }
    }
    Label {
        visible: !root.tasks.length && !root.stages.some(s => !!s.id)
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        text: Design.UiText.get("尚无关联任务")
        color: Design.Theme.secondary
        font.pixelSize: 12
    }
}
