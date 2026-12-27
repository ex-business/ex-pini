pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id: pane
    required property var controller
    required property var requirements
    required property var choices
    required property var tasks
    property string selectedRequirement: ""
    readonly property var selected: requirements.find(r => r.id === selectedRequirement) || ({})
    readonly property var legacy: tasks.filter(t => !t.requirement)
    signal taskRequested(string workflow)
    signal createTaskRequested(string requirement)
    signal configureRequested()
    signal conversationRequested(string requirement)
    signal stageLocated(var target)
    property string failure: ""
    property int selectedRevision: 0
    property bool showAllTaskVersions: false
    onSelectedRevisionChanged: showAllTaskVersions = false
    readonly property var shown: selected.versions?.find(v => v.revision === selectedRevision) || selected
    readonly property var shownFlow: (controller.teamRuntime?.data.requirementFlows || []).find(f => f.requirement === selected.id && f.revision === shown.revision) || ({})
    readonly property bool sealed: shownFlow.state === 4
    onSelectedRequirementChanged: { selectedRevision = 0; showAllTaskVersions = false }
    spacing: 6
    onRequirementsChanged: if (selectedRequirement && !selected.id) selectedRequirement = ""
    function inspectStage(requirement, revision, task) {
        selectedRequirement = requirement
        selectedRevision = revision
        // 先完成需求上下文切换，再定位阶段；跳转期间用户切换需求时不覆盖新选择。
        Qt.callLater(() => {
            if (selectedRequirement === requirement && shown.revision === revision) {
                requirementFlow.inspectTask(task)
                stageLocated(requirementFlow)
            }
        })
    }
    Design.ProjectRequirementDialog {
        id: editor; runtime: pane.controller.teamRuntime; project: pane.controller.currentProjectId
        onSaved: requirement => { pane.selectedRequirement = requirement; pane.selectedRevision = 0; pane.conversationRequested(requirement) }
    }
    Design.WindowHeadingRow {
        promote: !!pane.selected.id
        visible: !!pane.selected.id || pane.requirements.length > 0
        Layout.maximumWidth: pane.selected.id ? Infinity : Design.ChatPreferences.textWidth
        Layout.alignment: Qt.AlignHCenter
        Layout.fillWidth: true
        Design.DialogAction { visible: !!pane.selected.id; quiet: true; text: Design.UiText.get("项目需求"); onClicked: pane.selectedRequirement = "" }
        Design.InterfaceLabel { Layout.fillWidth: true; textFormat: Text.PlainText; text: pane.selected.name || Design.UiText.get("项目需求"); color: Design.Theme.text; font.bold: true; font.pixelSize: Design.Theme.bodySize; elide: Text.ElideRight }
        Design.DialogAction { visible: !!pane.selected.id; quiet:true; text: Design.UiText.get("返回需求会话"); onClicked:pane.conversationRequested(pane.selected.id) }
        Design.DialogAction { visible: !!pane.selected.id; text: Design.UiText.get("编辑需求"); enabled: !!pane.controller.teamRuntime && pane.controller.teamRuntime.writable; onClicked: editor.begin(pane.selected) }
        Design.DialogAction { visible: !pane.selected.id; primary: true; text: Design.UiText.get("新建需求"); enabled: !!pane.controller.teamRuntime && pane.controller.teamRuntime.writable && (!pane.selected.id || pane.shown.revision === pane.selected.revision); onClicked: { if (pane.selected.id) pane.createTaskRequested(pane.selected.id); else pane.conversationRequested("") } }
    }
    Design.WorkbenchEmptyState {
        visible: !pane.selected.id && !pane.requirements.length; Layout.fillWidth: true; iconName: "file"
        heading: Design.UiText.get("先定义需求，再拆分任务")
        description: Design.UiText.get("需求记录目标和验收标准，任务承担交付，执行记录保留每次尝试。")
        actionText: Design.UiText.get("新建需求")
        actionEnabled: !!pane.controller.teamRuntime && pane.controller.teamRuntime.writable
        onActionRequested: pane.conversationRequested("")
    }
    Repeater {
        model: pane.selected.id ? [] : pane.requirements
        delegate: Design.RequirementActivityMessage {
            required property var modelData
            Layout.fillWidth: true
            Layout.maximumWidth: Design.ChatPreferences.textWidth
            Layout.alignment: Qt.AlignHCenter
            entry: modelData
            taskCount: pane.tasks.filter(t => t.requirement === modelData.id && t.requirementVersion === modelData.revision).length
            onClicked: pane.conversationRequested(modelData.id)
        }
    }
    ColumnLayout {
        visible: !!pane.selected.id; Layout.fillWidth: true; spacing: 12
        RowLayout {
            Layout.fillWidth: true
            Design.InterfaceLabel { Layout.fillWidth: true; text: Design.UiText.get("需求版本") + " · v" + (pane.shown.revision || 1); color: Design.Theme.secondary }
            Design.IconButton { iconName: "back"; tooltip: Design.UiText.get("上一版本"); enabled: pane.shown.revision > 1; onClicked: pane.selectedRevision = pane.shown.revision - 1 }
            Design.IconButton { iconName: "forward"; tooltip: Design.UiText.get("下一版本"); enabled: pane.shown.revision < pane.selected.revision; onClicked: pane.selectedRevision = pane.shown.revision + 1 }
            Design.DialogAction { visible: pane.shown.revision !== pane.selected.revision; quiet: true; text: Design.UiText.get("返回最新版"); onClicked: pane.selectedRevision = 0 }
        }
        Design.InterfaceLabel { visible: !!pane.selected.id && pane.shown.revision !== pane.selected.revision; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("历史版本只读，返回最新版后新建任务。"); color: Design.Theme.secondary }
        Design.InterfaceLabel { visible: !pane.shownFlow.id; text: "v" + (pane.shown.revision || 1) + " · " + Design.UiText.get(["草稿","待审核","已确认","已验收"][pane.shown.state || 0]); color: Design.Theme.secondary }
        Design.ProjectTaskResult { id: requirementBody; Layout.fillWidth: true; controller: pane.controller; identity: "requirement:" + pane.selected.id + ":" + pane.shown.revision; source: pane.shown.description || "" }
        Design.InterfaceLabel { text: Design.UiText.get("验收标准"); color: Design.Theme.text; font.bold: true }
        Design.ProjectTaskResult { id: acceptanceBody; Layout.fillWidth: true; controller: pane.controller; identity: "acceptance:" + pane.selected.id + ":" + pane.shown.revision; source: pane.shown.acceptance || "" }
        Design.RequirementFlowPane { id: requirementFlow; navigationReady: requirementBody.layoutReady && acceptanceBody.layoutReady; Layout.fillWidth: true; controller: pane.controller; requirement: Object.assign({},pane.shown,{id:pane.selected.id}); currentVersion: pane.shown.revision === pane.selected.revision; choices: pane.choices }
        RowLayout {
            Layout.fillWidth: true
            Design.InterfaceLabel { Layout.fillWidth: true; text: pane.showAllTaskVersions ? Design.UiText.get("全部版本任务") : Design.UiText.get("需求任务") + " · v" + (pane.shown.revision || 1); color: Design.Theme.text; font.bold: true }
            Design.DialogAction { quiet: true; text: Design.UiText.get(pane.showAllTaskVersions ? "仅当前版本" : "查看全部版本任务"); onClicked: pane.showAllTaskVersions = !pane.showAllTaskVersions }
        }
        Repeater {
            model: pane.tasks.filter(t => t.requirement === pane.selected.id && (pane.showAllTaskVersions || t.requirementVersion === pane.shown.revision))
            delegate: Design.ProjectEntryCard {
                required property var modelData
                Layout.fillWidth: true; title: modelData.title; iconName: "branch"
                detail: Design.UiText.get("已完成") + " " + modelData.complete + "/" + modelData.tasks.length + " · v" + modelData.requirementVersion + (modelData.requirementVersion !== pane.shown.revision ? " · " + Design.UiText.get("关联旧版需求") : "")
                onClicked: pane.taskRequested(modelData.id)
            }
        }
        Design.DialogAction { visible: pane.shown.revision === pane.selected.revision; quiet: true; text: Design.UiText.get("手动补充任务"); enabled: !pane.sealed && !!pane.controller.teamRuntime && pane.controller.teamRuntime.writable; onClicked: pane.createTaskRequested(pane.selected.id) }
        Design.DialogAction { visible: pane.legacy.some(t => !!t.logicalId); text: Design.UiText.get("关联已有任务"); enabled: !pane.sealed; onClicked: attach.open() }
    }
    Design.InterfaceLabel { Layout.maximumWidth: Design.ChatPreferences.textWidth; Layout.alignment: Qt.AlignHCenter; visible: !pane.selected.id && !!pane.legacy.length; text: Design.UiText.get("未关联需求的历史任务"); color: Design.Theme.secondary }
    Repeater {
        model: pane.selected.id ? [] : pane.legacy
        delegate: Design.ProjectEntryCard {
            required property var modelData
            Layout.fillWidth: true; Layout.maximumWidth: Design.ChatPreferences.textWidth; Layout.alignment: Qt.AlignHCenter; title: modelData.title; iconName: "branch"
            detail: Design.UiText.get("保留原任务与执行记录")
            onClicked: pane.taskRequested(modelData.id)
        }
    }
    Design.WorkbenchDialog {
        id: attach; title: Design.UiText.get("关联已有任务"); sizeClass: Design.WorkbenchDialog.Wide; parent: Overlay.overlay; centered: true
        contentItem: ScrollView {
            id: body; clip: true; contentWidth: availableWidth
            ColumnLayout {
                width: body.availableWidth; spacing: 12
                Design.InterfaceLabel { Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("只补齐需求归属，保留任务、执行历史和会话，不重新执行。"); color: Design.Theme.secondary }
                Repeater {
                    model: pane.legacy.filter(t => !!t.logicalId)
                    delegate: Design.DialogAction {
                        required property var modelData
                        Layout.fillWidth: true; text: modelData.title; enabled: !!pane.controller.teamRuntime && pane.controller.teamRuntime.writable
                        onClicked: { if (pane.controller.teamRuntime.attachTaskRequirement(modelData.logicalId,pane.selected.id)) { pane.failure = ""; attach.close() } else pane.failure = pane.controller.teamRuntime.error }
                    }
                }
                Design.InterfaceLabel { visible: !!pane.failure; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.error(pane.failure); color: Design.Theme.warning }
            }
        }
        footer: Design.WorkbenchDialogActions { primaryText: Design.UiText.get("完成"); onPrimaryRequested: attach.close(); onCancelled: attach.close() }
    }
}
