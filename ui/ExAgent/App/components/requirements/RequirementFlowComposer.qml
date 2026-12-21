pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Design.WorkbenchDialog {
    id: dialog
    // 角色配置需要固定需求上下文，沿用统一的模态遮罩与焦点边界。
    modal: true
    required property var runtime
    required property var choices
    property var requirement: ({})
    property var selections: ["","","",""]
    property string failure: ""
    readonly property var roles: ["需求分析","需求审核","开发","测试"]
    readonly property var scopes: choices.filter((c,i,a) => a.findIndex(x => x.team === c.team && x.workspace === c.workspace) === i).map(c => ({id:c.team+":"+c.workspace,name:c.teamName+" · "+c.workspaceName,team:c.team,workspace:c.workspace}))
    readonly property var scope: scopes.find(c => c.id === context.currentValue) || ({})
    readonly property var candidates: choices.filter(c => c.team === scope.team && c.workspace === scope.workspace)
    readonly property bool complete: selections.every(id => candidates.some(c => c.id === id)) && new Set(selections.map(id => candidates.find(c => c.id === id)?.assignment)).size === 4 && Number(score.text)>=1 && Number(score.text)<=100 && Number(rounds.text)>=1 && Number(rounds.text)<=3
    title: Design.UiText.get("配置需求流程"); sizeClass: Design.WorkbenchDialog.Wide; anchors.centerIn: Overlay.overlay
    function resetRoles() { selections = roles.map(role => candidates.find(c => c.role === role)?.id || "") }
    function begin(record) { requirement=record; failure=""; score.text="90"; rounds.text="2"; open(); resetRoles() }
    contentItem: ScrollView {
        id: body; contentWidth: availableWidth; clip: true
        ColumnLayout {
            width: body.availableWidth; spacing: 12
            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; text: (dialog.requirement.name || "") + " · v" + (dialog.requirement.revision || 1); color: Design.Theme.text; font.bold: true }
            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("需求分析 → 任务分解 → 计划评审 → 开发实现 → 测试验证"); color: Design.Theme.secondary }
            Design.DialogSelect { id: context; Layout.fillWidth: true; model: dialog.scopes; textRole: "name"; valueRole: "id"; Accessible.name: Design.UiText.get("团队与工作区"); onCurrentValueChanged: dialog.resetRoles() }
            Repeater {
                model: dialog.roles
                delegate: RowLayout {
                    required property string modelData
                    required property int index
                    id: row; Layout.fillWidth: true
                    Label { text: Design.UiText.get(row.modelData); color: Design.Theme.text; Layout.preferredWidth: 72 }
                    Design.DialogSelect { Layout.fillWidth: true; model: dialog.candidates; textRole: "name"; valueRole: "id"; Accessible.name: Design.UiText.get("角色会话") + " · " + row.modelData; currentIndex: dialog.candidates.findIndex(c => c.id === dialog.selections[row.index]); onActivated: { const next=dialog.selections.slice(); next[row.index]=currentValue || ""; dialog.selections=next } }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                Label { text: Design.UiText.get("最低评审分数"); color: Design.Theme.secondary; Layout.fillWidth: true }
                Design.DialogInput { id: score; Layout.preferredWidth: 90; text: "90"; validator: IntValidator { bottom: 1; top: 100 }
                    Accessible.name: Design.UiText.get("最低评审分数") }
            }
            RowLayout {
                Layout.fillWidth: true
                Label { text: Design.UiText.get("每阶段最多尝试轮次"); color: Design.Theme.secondary; Layout.fillWidth: true }
                Design.DialogInput { id: rounds; Layout.preferredWidth: 90; text: "2"; validator: IntValidator { bottom: 1; top: 3 }
                    Accessible.name: Design.UiText.get("每阶段最多尝试轮次") }
            }
            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("保存不执行。开始后允许限次分析返工；评审达标仍需人工放行。生成交付任务后，另行确认开发与验证。测试未通过可在轮次上限内返工，异常和结果未知不会自动重放。"); color: Design.Theme.secondary }
            Label { visible: !!dialog.failure; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.error(dialog.failure); color: Design.Theme.warning }
        }
    }
    footer: Design.WorkbenchDialogActions {
        primaryText: Design.UiText.get("保存流程草稿"); primaryEnabled: !!dialog.runtime && dialog.runtime.writable && dialog.complete
        onPrimaryRequested: {
            const id=dialog.runtime.createRequirementFlow({requirement:dialog.requirement.id,revision:dialog.requirement.revision,bindings:dialog.selections,minScore:Number(score.text),maxRounds:Number(rounds.text)})
            if(id)dialog.close();else dialog.failure=dialog.runtime.error
        }
        onCancelled: dialog.close()
    }
}
