pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
Design.WorkbenchDialog {
    id: dialog
    // 版本编辑与需求选择属于同一项目，确认前不允许穿透切换工作台。
    modal: true
    required property var runtime
    required property string project
    required property var requirements
    property var record: ({})
    property var selection: []
    property string failure: ""
    signal saved(string version)
    title: Design.UiText.get("交付版本")
    sizeClass: Design.WorkbenchDialog.Wide
    anchors.centerIn: Overlay.overlay
    function begin(value) {
        record=value || ({});name.text=record.name || "";goal.text=record.goal || "";failure=""
        selection=(record.requirements || []).map(r => ({id:r.id,revision:r.revision}));open();name.forceActiveFocus()
    }
    function save(state) {
        const id=runtime.saveProjectVersion({id:record.id || "",project:project,revision:record.revision || 0,name:name.text.trim(),goal:goal.text.trim(),state:state,requirements:selection})
        if(id){ saved(id);close() }else failure=runtime.versionError
    }
    contentItem: ScrollView {
        id: body; contentWidth: availableWidth; clip: true
        ColumnLayout {
            width: body.availableWidth; spacing: 12
            Design.DialogInput { id: name; Layout.fillWidth: true; maximumLength: 80; placeholderText: Design.UiText.get("版本名称，例如 v0.1.0"); Accessible.name: placeholderText }
            Label { text: Design.UiText.get("版本目标"); color: Design.Theme.secondary }
            Design.DialogTextArea { id: goal; Layout.fillWidth: true; Layout.preferredHeight: 100; Accessible.name: Design.UiText.get("版本目标") }
            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("选择需求修订，提交后冻结范围；不会启动任务或批准执行。"); color: Design.Theme.secondary }
            Label { visible: !dialog.requirements.length; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("请先在项目需求中创建需求，再关联交付版本。"); color: Design.Theme.secondary }
            Label { visible: !!dialog.record.id; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("草稿保留原关联修订；取消勾选并重新选择可改用最新修订。"); color: Design.Theme.secondary }
            Repeater {
                model: dialog.requirements
                delegate: CheckBox {
                    id: requirementCheck
                    required property var modelData
                    Layout.fillWidth: true
                    checked: dialog.selection.some(r => r.id===modelData.id)
                    text: modelData.name + " · r" + (dialog.selection.find(r => r.id===modelData.id)?.revision || modelData.revision)
                    contentItem: Label { text: requirementCheck.text; leftPadding: 30; wrapMode: Text.Wrap; color: Design.Theme.text }
                    onToggled: { const values=dialog.selection.filter(r => r.id!==modelData.id);if(checked)values.push({id:modelData.id,revision:modelData.revision});dialog.selection=values }
                }
            }
            Label { visible: !!dialog.failure; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.error(dialog.failure); color: Design.Theme.warning }
        }
    }
    footer: Design.WorkbenchDialogActions {
        primaryText: Design.UiText.get("提交版本")
        primaryEnabled: !!dialog.runtime && dialog.runtime.writable && !!name.text.trim() && !!goal.text.trim() && goal.text.length<=2048 && dialog.selection.length>0
        secondaryText: Design.UiText.get("保存草稿")
        onPrimaryRequested: dialog.save(1)
        onSecondaryRequested: { if(dialog.runtime && dialog.runtime.writable && name.text.trim() && goal.text.trim() && goal.text.length<=2048)dialog.save(0) }
        onCancelled: dialog.close()
    }
}
