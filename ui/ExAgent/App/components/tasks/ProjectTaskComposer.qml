pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 模板只复用当前项目已授权的独立会话；不自动扩大权限或静默执行。
Design.WorkbenchDialog {
    id: dialog
    required property var runtime
    required property var choices
    signal saved(string workflow)
    property var selections: ["", "", "", ""]
    property string failure: ""
    property string projectTask: ""
    property string requirement: ""
    property string validatedGoal: ""
    property string validatedPlan: ""
    property var preview: ({})
    readonly property var roles: ["需求分析", "需求审核", "开发", "测试"]
    readonly property var contexts: choices.filter((c,i,all) => all.findIndex(x => x.team === c.team && x.workspace === c.workspace) === i).map(c => ({id:c.team + ":" + c.workspace, name:c.teamName + " · " + c.workspaceName, team:c.team, workspace:c.workspace}))
    readonly property var context: contexts.find(c => c.id === scope.currentValue) || ({})
    readonly property var scoped: choices.filter(c => c.team === context.team && c.workspace === context.workspace)
    readonly property string goalText: taskName.text.trim() + "\n" + goal.text.trim()
    readonly property bool complete: !!taskName.text.trim() && !!goal.text.trim() && goalText.length <= 4096 && selections.every(id => scoped.some(c => c.id === id)) && new Set(selections.map(id => (scoped.find(c => c.id === id) || {}).assignment)).size === 4
    title: Design.UiText.get("新建项目任务")
    sizeClass: WorkbenchDialog.Wide; modal: true; anchors.centerIn: Overlay.overlay
    function resetRoles() {
        selections = roles.map(role => (scoped.find(c => c.role === role) || {}).id || "")
        invalidate()
    }
    function invalidate() { validatedPlan = ""; preview = ({}); failure = "" }
    function beginForRequirement(id) { begin(); requirement = id }
    function begin() { requirement = ""; projectTask = ""; taskName.clear(); goal.text = ""; invalidate(); open(); resetRoles(); taskName.forceActiveFocus() }
    function retry(record) {
        begin(); projectTask = record.logicalId || record.id;
        taskName.text = record.title;
        const original = record.tasks[0]?.plan?.goal || "";
        goal.text = original.startsWith(record.title + "\n") ? original.slice(record.title.length + 1) : original;
    }
    function check() {
        const plan = JSON.parse(runtime.planTemplate())
        const keys = ["analysis", "review", "development", "validation"]
        const instructions = ["明确需求范围、约束、任务拆分和验收标准。", "独立审核前置需求，给出评分依据、阻塞项及PASS或BLOCK结论；不得自审，评分不等同人工放行。", "根据已审核需求完成目标中明确授权的开发或设计；未授权写入时只输出方案。", "按验收要求检查前置成果，记录实际证据与未验证项；不新增、不修改、不运行单元测试。"]
        plan.steps = keys.map((key,i) => ({key:key, binding:selections[i], title:roles[i], kind:i === 1 ? 2 : 1,
            prompt:instructions[i] + "\n遵循当前项目已有规范与权限；不扩大范围。", dependencies:keys.slice(0,i)}))
        const json = JSON.stringify(plan)
        preview = runtime.previewPlan(goalText,json)
        if (preview.id) { validatedGoal = goalText; validatedPlan = json; failure = "" }
        else { validatedPlan = ""; failure = runtime.error }
    }
    contentItem: ScrollView {
        id: body; contentWidth: availableWidth; clip: true
        ColumnLayout {
            width: body.availableWidth; spacing: 10
            Design.DialogInput { id: taskName; Layout.fillWidth: true; maximumLength: 120; placeholderText: Design.UiText.get("任务名称"); Accessible.name: placeholderText; onTextChanged: dialog.invalidate() }
            Design.DialogTextArea { id: goal; Layout.fillWidth: true; Layout.preferredHeight: 110; placeholderText: Design.UiText.get("任务目标、范围与验收要求"); Accessible.name: placeholderText; onTextChanged: dialog.invalidate() }
            Label { text: Design.UiText.get("团队与工作区"); color: Design.Theme.secondary }
            Design.DialogSelect { id: scope; Layout.fillWidth: true; model: dialog.contexts; textRole: "name"; valueRole: "id"; Accessible.name: Design.UiText.get("团队与工作区"); onCurrentValueChanged: dialog.resetRoles() }
            Repeater {
                model: dialog.roles
                delegate: RowLayout {
                    id: roleRow
                    required property string modelData
                    required property int index
                    Layout.fillWidth: true
                    Label { text: Design.UiText.get(modelData); Layout.preferredWidth: 70; color: Design.Theme.text }
                    Design.DialogSelect {
                        Layout.fillWidth: true; model: dialog.scoped; textRole: "name"; valueRole: "id"
                        Accessible.name: Design.UiText.get("角色会话") + " · " + modelData
                        currentIndex: dialog.scoped.findIndex(c => c.id === dialog.selections[roleRow.index])
                        onActivated: { const next = dialog.selections.slice(); next[roleRow.index] = currentValue || ""; dialog.selections = next; dialog.invalidate() }
                    }
                }
            }
            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("需要同一团队、同一工作区的四个独立任职会话。保存仅创建草稿，开始任务才执行；审查结果仍需单独通过或返工。"); color: Design.Theme.secondary }
            Label { visible: !!dialog.preview.id; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("预览通过：分析 → 审核 → 开发 → 测试。会沿用所选会话的模型与权限。"); color: Design.Theme.text }
            Label { visible: !!dialog.failure; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; text: Design.UiText.error(dialog.failure); color: Design.Theme.warning }
            Design.DialogAction { text: Design.UiText.get("预览任务流程"); enabled: dialog.complete && !!dialog.runtime; onClicked: dialog.check() }
        }
    }
    footer: Design.WorkbenchDialogActions {
        primaryText: Design.UiText.get("保存任务草稿")
        primaryEnabled: !!dialog.runtime && dialog.runtime.writable && dialog.complete && !!dialog.validatedPlan && dialog.validatedGoal === dialog.goalText
        onPrimaryRequested: {
            const id = dialog.runtime.createPlan(dialog.validatedGoal, dialog.validatedPlan, dialog.projectTask, dialog.requirement)
            if (id) { dialog.saved(id); dialog.close() } else dialog.failure = dialog.runtime.error
        }
        onCancelled: dialog.close()
    }
}
