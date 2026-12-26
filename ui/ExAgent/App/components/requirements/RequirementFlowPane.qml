pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id: pane
    required property var controller
    required property var requirement
    required property var choices
    property bool currentVersion: true
    property bool navigationReady: true
    readonly property var runtime: controller.teamRuntime
    readonly property var runtimeData: runtime ? runtime.data : ({})
    readonly property var record: (runtimeData.requirementFlows || []).find(f => f.requirement === requirement.id && f.revision === requirement.revision) || ({})
    readonly property var details: { const revision=runtimeData.revision; return record.id && runtime ? runtime.requirementFlowDetails(record.id) : ({}) }
    readonly property var flowStates: ({draft:0,active:1,paused:2,cancelled:3,complete:4,blocked:5})
    readonly property var phaseIds: ({analysis:1,decomposition:2,acceptance:6})
    property int selectedStage: -1
    property string failure: ""
    readonly property int currentStage: details.phase === phaseIds.analysis ? 0 : details.phase === phaseIds.decomposition ? 1 : details.phase === phaseIds.acceptance && details.stages?.[3]?.id ? 3 : 2
    readonly property var stage: (details.stages || [])[selectedStage < 0 ? currentStage : selectedStage] || ({})
    readonly property var phases: ["流程草稿","需求分析","任务分解","需求与计划评审","开发实现","测试验证","待需求验收","需求已完成","流程已阻塞","流程已暂停","流程已取消"]
    readonly property string contextKey: (requirement.id || "") + ":" + (requirement.revision || 0) + ":" + (record.id || "")
    onContextKeyChanged: { selectedStage = -1; failure=""; menu.close(); cancel.close(); retry.close(); feedback.close(); composer.close(); history.close(); executionDetails.close() }
    spacing: 12
    function act(operation, targetId) { failure=""; if (!runtime.requirementFlowAction(targetId || record.id,operation))failure=runtime.error }
    function inspectTask(task) {
        // 仅在当前修订的真实阶段中定位，失效链接回到当前阶段而不是沿用旧选择。
        selectedStage = task ? (details.stages || []).findIndex(entry => entry.id === task) : -1
    }
    Design.TeamWorkflowDetails { id: executionDetails; runtime: pane.runtime }
    Design.WorkbenchDialog {
        id: history; title: Design.UiText.get("分析与评审历史"); sizeClass: Design.WorkbenchDialog.Wide; parent: Overlay.overlay; centered: true
        contentItem: ScrollView {
            id: historyBody; contentWidth: availableWidth; clip: true
            ColumnLayout {
                width: historyBody.availableWidth; spacing: 10
                Repeater {
                    model: pane.record.planning || []
                    delegate: Design.DialogAction {
                        required property string modelData
                        required property int index
                        Layout.fillWidth: true; text: Design.UiText.get("分析轮次") + " " + (index + 1) + " · " + modelData.slice(0,8)
                        onClicked: { history.close(); executionDetails.show(modelData) }
                    }
                }
            }
        }
        footer: Design.WorkbenchDialogActions { primaryText: Design.UiText.get("完成"); onPrimaryRequested: history.close(); onCancelled: history.close() }
    }
    Design.TeamReviewFeedback {
        id: feedback; runtime: pane.runtime
        property string flowId: ""
        onReviewSaved: task => { if(flowId === pane.record.id && (pane.record.state === pane.flowStates.paused || pane.record.state === pane.flowStates.blocked))pane.act(3,flowId) }
    }
    Design.RequirementFlowComposer { id: composer; runtime: pane.runtime; choices: pane.choices }
    Design.WorkbenchConfirmDialog {
        id: retry; property string targetId: ""; onAboutToShow: targetId=pane.record.id
        title: Design.UiText.get("重新派发失败任务"); message: Design.UiText.get("仅为已结束的失败任务创建新执行，保留原记录及已通过任务。仍受轮次上限和当前权限约束；运行或结果未知时不会重新派发。"); primaryText: Design.UiText.get("确认重新派发")
        onPrimaryRequested: { pane.act(8,retry.targetId); if(!pane.failure)close();else { detail=pane.failure; detailIsError=true } }
    }
    Design.WorkbenchConfirmDialog {
        id: cancel; property string targetId: ""; onAboutToShow: targetId=pane.record.id
        title: Design.UiText.get("取消需求流程"); message: Design.UiText.get("停止未开始的阶段并请求停止运行中的任务。保留需求、任务、会话和执行证据，不撤销文件修改。"); primaryText: Design.UiText.get("取消流程"); destructive: true
        onPrimaryRequested: { pane.act(7,cancel.targetId); if(!pane.failure)close();else { detail=pane.failure; detailIsError=true } }
    }
    RowLayout {
        Layout.fillWidth: true
        Design.InterfaceLabel { Layout.fillWidth: true; text: Design.UiText.get("需求流程"); color: Design.Theme.text; font.bold: true }
        Design.DialogAction { visible: !pane.record.id; text: Design.UiText.get("配置需求流程"); primary: true; enabled: pane.currentVersion && !!pane.runtime && pane.runtime.writable; onClicked: composer.begin(pane.requirement) }
        Design.IconButton { id: more; visible: !!pane.record.id; iconName: "dots"; tooltip: Design.UiText.get("流程操作"); onClicked: menu.popup(more,0,more.height) }
    }
    Design.InterfaceLabel { visible: !pane.record.id; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("先分析与拆解，再评审计划；通过后生成交付任务，不让每个任务重复四角色流程。"); color: Design.Theme.secondary }
    ColumnLayout {
        visible: !!pane.record.id; Layout.fillWidth: true; spacing: 12
        RowLayout {
            Layout.fillWidth: true
            Design.InterfaceLabel { Layout.fillWidth: true; text: Design.UiText.get(pane.phases[pane.details.phase || 0]); color: Design.Theme.text; font.bold: true }
            Design.InterfaceLabel { visible: pane.details.verdict?.score !== undefined; text: String(pane.details.verdict?.score || 0) + " / 100"; color: Design.Theme.secondary }
        }
        Flow {
            Layout.fillWidth: true; spacing: 8
            Design.DialogAction { visible: pane.record.state === pane.flowStates.draft || pane.record.state === pane.flowStates.paused; primary: true; text: Design.UiText.get(pane.record.state === pane.flowStates.draft ? "开始需求分析" : "恢复流程"); enabled: !!pane.runtime && pane.runtime.writable; onClicked: pane.act(1) }
            Design.DialogAction { visible: pane.record.state === pane.flowStates.active && !(pane.record.jobs || []).length && pane.stage.id && pane.details.stages?.[2]?.state === 4 && pane.details.stages?.[2]?.reviewDecision === 0; primary: true; text: Design.UiText.get("通过评审并生成任务"); enabled: !!pane.runtime && pane.runtime.writable && pane.details.verdict?.decision === 1 && pane.details.verdict?.score >= pane.record.minScore; onClicked: pane.act(2) }
            Design.DialogAction { visible: pane.record.state === pane.flowStates.active && (pane.record.jobs || []).length > 0 && pane.record.deliveryConsent === 0; primary: true; text: Design.UiText.get("开始开发与验证"); enabled: !!pane.runtime && pane.runtime.writable; onClicked: pane.act(4) }
            Design.DialogAction { visible: pane.details.phase === pane.phaseIds.acceptance; primary: true; text: Design.UiText.get(pane.record.acceptance===undefined?"完成需求验收":"进入验收会话"); enabled: !!pane.runtime && pane.runtime.writable && (pane.record.acceptance===undefined?!!pane.details.acceptanceReady:pane.details.stages?.[3]?.state===4); onClicked: { if(pane.record.acceptance===undefined)pane.act(5);else { const opened=pane.runtime.openHumanParticipation(pane.details.stages[3].id);pane.failure=opened.error || "" } } }
            Design.DialogAction { visible: (pane.details.stages?.[2]?.state === 4 || pane.record.state === pane.flowStates.blocked) && !(pane.record.jobs || []).length && (pane.record.planning || []).length < pane.record.maxRounds && pane.record.state !== pane.flowStates.cancelled && pane.record.state !== pane.flowStates.complete; text: Design.UiText.get("返回分析与拆解"); enabled: !!pane.runtime && pane.runtime.writable; onClicked: { if(pane.details.stages?.[2]?.state === 4 && pane.details.stages?.[2]?.reviewDecision === 0){ feedback.flowId=pane.record.id; feedback.review(pane.details.stages[2].id) } else pane.act(3) } }
        }
        Design.InterfaceLabel { Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("评审门槛") + " " + (pane.record.minScore || 0) + " · " + Design.UiText.get("分析轮次") + " " + (pane.record.planning || []).length + "/" + (pane.record.maxRounds || 1) + " · " + Design.UiText.get("任务通过") + " " + (pane.details.complete || 0) + "/" + (pane.record.jobs || []).length; color: Design.Theme.secondary }
        Design.ProjectLeadReview {
            Layout.fillWidth: true
            requirements: pane.runtimeData?.requirements || []
            overview: pane.details.executionOverview
            members: pane.controller.directory?.data?.members || []
        }
        Design.InterfaceLabel { visible: !!pane.record.detail; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; text: Design.UiText.error(pane.record.detail || ""); color: Design.Theme.warning }
        Design.FlowHealth { Layout.fillWidth: true; runtime: pane.runtime; flow: pane.details }
        Flow {
            Layout.fillWidth: true; spacing: 6
            Repeater {
                model: pane.details.stages?.[3]?.id ? ["需求分析","任务分解","需求与计划评审","整体验收"] : ["需求分析","任务分解","需求与计划评审"]
                delegate: Design.WorkbenchTab {
                    required property int index
                    required property string modelData
                    text: Design.UiText.get(modelData)
                    checked: index === (pane.selectedStage < 0 ? pane.currentStage : pane.selectedStage)
                    onClicked: pane.selectedStage = index
                }
            }
        }
        Design.HumanParticipationCard {
            runtime:pane.runtime
            readonly property var participation: { const revision=pane.runtimeData.revision; return pane.stage.id ? pane.runtime.humanParticipation(pane.stage.id) : ({}) }
            visible: !!participation.id
            Layout.fillWidth: true
            request: participation; actionable: true
            onParticipateRequested: { const result=pane.runtime.openHumanParticipation(pane.stage.id); pane.failure=result.error || "" }
        }
        Design.ProjectTaskResult { Layout.fillWidth: true; controller: pane.controller; identity: pane.stage.id || ""; evidenceTask: pane.stage.id || ""; source: pane.stage.result || "" }
        Design.DialogAction {
            visible: !!pane.stage.id; quiet: true; text: Design.UiText.get("查看阶段执行")
            onClicked: executionDetails.show(pane.stage.workflow, pane.stage.id)
        }
        Design.DialogAction { visible: !!pane.stage.id; quiet: true; text: Design.UiText.get("复制阶段成果"); enabled: !!pane.stage.result; onClicked: pane.controller.copyText(pane.stage.result) }
    }
    Design.ContextMenu {
        id: menu
        Design.ContextMenuItem { text: Design.UiText.get("分析与评审历史") + " · " + (pane.record.planning || []).length; onTriggered: history.open() }
        Design.ContextMenuItem { text: Design.UiText.get("重新派发失败任务"); visible: !!pane.details.repeatAcceptance && !pane.details.recovery?.mode; onTriggered: retry.open() }
        Design.ContextMenuItem { text: Design.UiText.get("暂停流程"); visible: pane.record.state === pane.flowStates.active; onTriggered: pane.act(6) }
        Design.ContextMenuItem { text: Design.UiText.get("取消需求流程"); visible: pane.record.state !== pane.flowStates.cancelled && pane.record.state !== pane.flowStates.complete; onTriggered: cancel.open() }
    }
    Design.InterfaceLabel { visible: !!pane.failure; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.error(pane.failure); color: Design.Theme.warning }
}
