pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 需求版本由宿主原子追加；取消不写入，状态是人工记录，不能代替模型审查门禁。
Design.WorkbenchDialog {
    id: dialog
    // 编辑期间阻止切换底层项目，避免表单与保存目标脱离当前上下文。
    modal: true
    required property var runtime
    required property string project
    property var record: ({})
    property string failure: ""
    signal saved(string requirement)
    title: Design.UiText.get(record.id ? "编辑需求" : "新建需求")
    sizeClass: Design.WorkbenchDialog.Wide; anchors.centerIn: Overlay.overlay
    function begin(value) {
        record = value || ({}); failure = ""
        name.text = record.name || ""; description.text = record.description || ""; acceptance.text = record.acceptance || ""
        statusSelect.currentIndex = record.state || 0; open(); name.forceActiveFocus()
    }
    contentItem: ScrollView {
        id: body; contentWidth: availableWidth; clip: true
        ColumnLayout {
            width: body.availableWidth; spacing: 12
            Design.DialogInput { id: name; Layout.fillWidth: true; maximumLength: 120; placeholderText: Design.UiText.get("需求名称"); Accessible.name: placeholderText }
            Label { text: Design.UiText.get("需求说明"); color: Design.Theme.secondary }
            Design.DialogTextArea { id: description; Layout.fillWidth: true; Layout.preferredHeight: 160; Accessible.name: Design.UiText.get("需求说明") }
            Label { text: Design.UiText.get("验收标准"); color: Design.Theme.secondary }
            Design.DialogTextArea { id: acceptance; Layout.fillWidth: true; Layout.preferredHeight: 110; Accessible.name: Design.UiText.get("验收标准") }
            Design.DialogSelect { id: statusSelect; Layout.fillWidth: true; model: [Design.UiText.get("草稿"),Design.UiText.get("待审核"),Design.UiText.get("已确认"),Design.UiText.get("已验收")]; Accessible.name: Design.UiText.get("需求状态") }
            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("保存会保留新版本；已有任务继续关联原需求版本，不自动执行或放行审查。"); color: Design.Theme.secondary }
            Label { visible: !!dialog.failure; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; text: Design.UiText.error(dialog.failure); color: Design.Theme.warning }
        }
    }
    footer: Design.WorkbenchDialogActions {
        primaryText: Design.UiText.get("保存需求")
        primaryEnabled: !!dialog.runtime && dialog.runtime.writable && !!name.text.trim() && !!description.text.trim() && description.text.length <= 8192 && !!acceptance.text.trim() && acceptance.text.length <= 4096
        onPrimaryRequested: {
            const id = dialog.runtime.saveRequirement({id:dialog.record.id || "", project:dialog.project, revision:dialog.record.revision || 0, name:name.text.trim(), description:description.text.trim(), acceptance:acceptance.text.trim(), state:statusSelect.currentIndex})
            if (id) { dialog.saved(id); dialog.close() } else dialog.failure = dialog.runtime.error
        }
        onCancelled: dialog.close()
    }
}
