pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
import "ProjectTaskPresentation.js" as Tasks
import "TeamWorkflowPresentation.js" as Presentation

ColumnLayout {
    id: pane
    required property var controller
    required property var configuration
    property string selectedWorkflow: ""
    property string selectedStep: ""
    property alias selectedRequirement: requirementsPane.selectedRequirement
    property alias selectedRequirementRevision: requirementsPane.selectedRevision
    property string failure: ""
    property string cancellingWorkflow: ""
    property int limit: 20
    property bool showHistory: false
    signal configureRequested()
    signal conversationRequested(string requirement)
    signal stageLocated(var target)
    readonly property var runtime: controller.teamRuntime
    readonly property var runtimeData: runtime ? runtime.data : ({})
    readonly property var groups: Tasks.build(runtimeData, configuration, controller.currentProjectId)
    readonly property var visibleGroups: groups.filter(g => showHistory || !Tasks.historical(g))
    readonly property var selected: groups.find(g => g.id === selectedWorkflow) || ({})
    readonly property var step: (selected.tasks || []).find(t => t.id === selectedStep) || Tasks.preferredStep(selected.tasks || [])
    readonly property var summary: { const revision = runtimeData.revision; return runtime && selected.id ? runtime.workflowDetails(selected.id) : ({}) }
    readonly property var choices: Tasks.choices(runtimeData, configuration, controller.currentProjectId, controller.projects.rows)
    onGroupsChanged: if (selectedWorkflow && !groups.some(g => g.id === selectedWorkflow)) { selectedWorkflow = ""; selectedStep = "" }
    function inspect(id) { selectedWorkflow = id; selectedStep = ""; const group = groups.find(g => g.id === id); requirementsPane.selectedRequirement = group?.requirement || "" }
    function inspectVersionExecution(workflow,task) {
        const planning=(runtimeData.requirementFlows || []).find(f => (f.planning || []).includes(workflow) || (f.acceptance || []).some(r => r.workflow === workflow))
        if(planning) {
            selectedWorkflow="";selectedStep=""
            requirementsPane.inspectStage(planning.requirement, planning.revision, task)
        } else {inspect(workflow);selectedStep=task}
    }
    function act(operation, workflow) { if (!runtime.workflowAction(workflow || selected.id, operation)) failure = runtime.error; else failure = "" }
    readonly property var waitingReview: (selected.tasks || []).find(t => t.kind === 2 && t.state === 4 && t.reviewDecision === 0) || ({})
    readonly property bool blockingError: (selected.errors || []).some(t => t.workflow === selected.id) && (summary.state === 4 || summary.state === 6)
    readonly property int primaryMode: summary.pending === summary.total && summary.total > 0 && summary.control === 0 ? 1 : waitingReview.id ? 2 : blockingError ? 3 : summary.control === 1 ? 4 : 0
    readonly property string projectTitle: (controller.projects.rows.find(r => r.kind === ProjectNavigator.ProjectRow && r.project === controller.currentProjectId) || {}).title || ""
    readonly property var requirement: Tasks.requirements(runtimeData,controller.currentProjectId).find(r => r.id === selected.requirement) || ({})
    readonly property string menuContextKey: (selected.id || "") + ":" + (step.id || "")
    onMenuContextKeyChanged: taskMenu.close()
    function primaryAction() {
        if (primaryMode === 1) { if (!runtime.approvePlan(selected.id)) failure = runtime.error; else failure = "" }
        else if (primaryMode === 2) { if (step.id !== waitingReview.id) selectedStep = waitingReview.id; else if (!runtime.action(waitingReview.id, 6)) failure = runtime.error }
        else if (primaryMode === 3) historyDialog.show(selected, 1)
        else if (primaryMode === 4) act(2)
    }
    spacing: 14
    Design.ProjectTaskComposer { id: composer; runtime: pane.runtime; choices: pane.choices; onSaved: workflow => pane.inspect(workflow) }
    Design.ProjectTaskHistoryDialog { id: historyDialog; runtime: pane.runtime; onInspectRequested: workflow => details.show(workflow) }
    Design.TeamWorkflowDetails { id: details; runtime: pane.runtime }
    Design.TeamReviewFeedback { id: feedback; runtime: pane.runtime }
    Design.WorkbenchConfirmDialog {
        id: cancelTask
        title: Design.UiText.get("取消项目任务")
        message: Design.UiText.get("停止未开始的阶段，并请求停止正在执行的阶段。保留会话与结果，不撤销文件修改。")
        primaryText: Design.UiText.get("取消任务"); destructive: true
        onPrimaryRequested: { pane.act(3, pane.cancellingWorkflow); if (!pane.failure) close(); else { detail = pane.failure; detailIsError = true } }
    }
    Design.ProjectRequirementPane {
        id: requirementsPane; visible: !pane.selected.id; Layout.fillWidth: true
        controller: pane.controller; choices: pane.choices; requirements: Tasks.requirements(pane.runtimeData,pane.controller.currentProjectId); tasks: pane.groups
        onTaskRequested: workflow => pane.inspect(workflow)
        onCreateTaskRequested: requirement => composer.beginForRequirement(requirement)
        onConfigureRequested: pane.configureRequested()
        onConversationRequested: requirement => pane.conversationRequested(requirement)
        onStageLocated: target => pane.stageLocated(target)
    }
    ColumnLayout {
        visible: !!pane.selected.id; Layout.fillWidth: true; spacing: 16
        Design.WindowHeadingRow {
            Layout.fillWidth: true; spacing: 8
            Design.DialogAction { quiet: true; Layout.maximumWidth: pane.width * 0.3; text: pane.projectTitle; Accessible.name: Design.UiText.get("返回项目概览"); onClicked: { pane.selectedWorkflow = ""; pane.selectedStep = ""; requirementsPane.selectedRequirement = "" } }
            Design.Icon { name: "right"; implicitWidth: 12; implicitHeight: 12 }
            Design.DialogAction { visible: !!pane.requirement.id; Layout.maximumWidth: Math.max(70,pane.width * 0.28); quiet: true; text: pane.requirement.name || ""; onClicked: { requirementsPane.selectedRequirement = pane.requirement.id; pane.selectedWorkflow = ""; pane.selectedStep = "" } }
            Design.Icon { visible: !!pane.requirement.id; name: "right"; implicitWidth: 12; implicitHeight: 12 }
            Design.InterfaceLabel { Layout.fillWidth: true; textFormat: Text.PlainText; text: pane.selected.title || ""; elide: Text.ElideRight; color: Design.Theme.text; font.bold: true }
            Design.IconButton {
                id: more; iconName: "dots"; tooltip: Design.UiText.get("任务操作")
                onClicked: taskMenu.popup(more, 0, more.height)
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Design.InterfaceLabel { text: Design.UiText.get(Presentation.state(pane.summary.state)); color: Design.Theme.secondary; Layout.fillWidth: true }
            Design.DialogAction {
                visible: pane.primaryMode !== 0; primary: true; enabled: !!pane.runtime && pane.runtime.writable
                text: Design.UiText.get(pane.primaryMode === 1 ? "开始任务" : pane.primaryMode === 2 ? (pane.step.id === pane.waitingReview.id ? "审查通过" : "查看待审结果") : pane.primaryMode === 3 ? "查看错误" : "恢复任务")
                onClicked: pane.primaryAction()
            }
        }
        Design.InterfaceLabel { visible: !!pane.requirement.id; Layout.fillWidth: true; text: Design.UiText.get("需求版本") + " v" + pane.selected.requirementVersion + (pane.selected.requirementVersion !== pane.requirement.revision ? " · " + Design.UiText.get("关联旧版需求") : ""); color: Design.Theme.secondary }
        Flow {
            Layout.fillWidth: true; spacing: 14
            Repeater {
                model: pane.selected.tasks || []
                delegate: AbstractButton {
                    id: stage
                    required property var modelData
                    width: Math.min(implicitWidth, pane.width); implicitHeight: 38
                    implicitWidth: caption.implicitWidth + 12
                    Accessible.name: Design.UiText.get("查看阶段") + " · " + modelData.role
                    onClicked: pane.selectedStep = modelData.id
                    ToolTip.visible: hovered; ToolTip.text: modelData.role + " · " + Design.UiText.get(Presentation.taskState(modelData.state))
                    contentItem: Text { id: caption; textFormat: Text.PlainText; text: stage.modelData.role + (stage.modelData.state === 4 ? "  ✓" : " · " + Design.UiText.get(Presentation.taskState(stage.modelData.state))); color: pane.step.id === stage.modelData.id ? Design.Theme.text : Design.Theme.secondary; font.pixelSize: Design.Theme.bodySize; font.bold: pane.step.id === stage.modelData.id; verticalAlignment: Text.AlignVCenter; elide: Text.ElideRight }
                    background: Item { Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 2; color: pane.step.id === stage.modelData.id ? Design.Theme.accent : "transparent" } }
                }
            }
        }
        Design.InterfaceLabel { visible: pane.blockingError; Layout.fillWidth: true; text: Design.UiText.get("当前阶段执行异常，请查看错误记录。"); wrapMode: Text.Wrap; color: Design.Theme.warning }
        Design.InterfaceLabel { visible: !!pane.step.id; Layout.fillWidth: true; textFormat: Text.PlainText; text: [pane.step.role, pane.step.model].filter(Boolean).join(" · "); color: Design.Theme.secondary; elide: Text.ElideRight }
        Design.ProjectTaskResult { Layout.fillWidth: true; controller: pane.controller; identity: pane.step.id || ""; evidenceTask: pane.step.id || ""; source: pane.step.result || "" }
        Design.DialogAction { visible: !!pane.step.session; quiet: true; text: Design.UiText.get("查看角色会话"); Layout.alignment: Qt.AlignRight; onClicked: pane.controller.selectSession(pane.step.session) }
    }
    Design.ContextMenu {
        id: taskMenu
        Design.ContextMenuItem { text: Design.UiText.get("复制当前阶段成果"); enabled: !!pane.step.result; onTriggered: pane.controller.copyText(pane.step.result) }
        Design.ContextMenuItem { text: Design.UiText.get("错误记录") + " · " + (pane.selected.errors || []).length; enabled: (pane.selected.errors || []).length > 0; onTriggered: historyDialog.show(pane.selected, 1) }
        Design.ContextMenuItem { text: Design.UiText.get("执行历史") + " · " + (pane.selected.attempts || []).length; onTriggered: historyDialog.show(pane.selected, 2) }
        Design.ContextMenuItem { text: Design.UiText.get("成果与执行详情"); onTriggered: details.show(pane.selected.id) }
        MenuSeparator {}
        Design.ContextMenuItem { text: Design.UiText.get("要求返工"); visible: pane.step.kind === 2 && pane.step.state === 4 && pane.step.reviewDecision === 0; enabled: !!pane.runtime && pane.runtime.writable; onTriggered: feedback.review(pane.step.id) }
        Design.ContextMenuItem { text: Design.UiText.get("暂停任务"); visible: pane.summary.manageable === 1 && pane.summary.control === 0; enabled: !!pane.runtime && pane.runtime.writable; onTriggered: pane.act(1) }
        Design.ContextMenuItem { text: Design.UiText.get("恢复任务"); visible: pane.summary.control === 1; enabled: !!pane.runtime && pane.runtime.writable; onTriggered: pane.act(2) }
        Design.ContextMenuItem { text: Design.UiText.get("重试此任务"); visible: !!pane.selected.logicalId && pane.summary.manageable !== 1 && pane.summary.uncertain === 0; enabled: !!pane.runtime && pane.runtime.writable; onTriggered: composer.retry(pane.selected) }
        Design.ContextMenuItem { text: Design.UiText.get("取消任务"); visible: pane.summary.manageable === 1 && pane.summary.control !== 2; enabled: !!pane.runtime && pane.runtime.writable; onTriggered: { pane.cancellingWorkflow = pane.selected.id; cancelTask.open() } }
    }
    Design.InterfaceLabel { visible: !!pane.failure; text: Design.UiText.error(pane.failure); textFormat: Text.PlainText; wrapMode: Text.Wrap; Layout.fillWidth: true; color: Design.Theme.warning }
}
