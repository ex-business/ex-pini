pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 关联入口来自真实执行记录；只显示当前需求修订，不将旧轮次冒充当前审核。
ColumnLayout {
    id: root
    required property var runtime
    property string projectId: ""
    property string requirementId: ""
    property int revision: 0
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
    spacing: 12
    Repeater {
        model: root.stages
        delegate: Design.DialogAction {
            required property var modelData
            required property int index
            visible: !!modelData.id
            Layout.fillWidth: true
            quiet: true
            text: Design.UiText.get(root.stageNames[index] || "查看阶段执行")
            enabled: !!modelData.workflow
            onClicked: root.executionRequested(modelData.workflow, modelData.id)
        }
    }
    Rectangle { visible: root.tasks.length > 0 && root.stages.some(s => !!s.id); Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
    Repeater {
        model: root.tasks
        delegate: Design.DialogAction {
            required property var modelData
            Layout.fillWidth: true
            quiet: true
            text: modelData.name
            enabled: !!modelData.current
            onClicked: root.executionRequested(modelData.current, "")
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
