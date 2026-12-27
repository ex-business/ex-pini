pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
ColumnLayout {
    id: root
    required property TaskRemote remote
    property var translate: value=>Design.UiText.get(String(value||""))
    readonly property var item: remote.item
    property string notice: ""
    spacing: 12
    Text { Layout.fillWidth: true; text: root.item.label || ""; color: Design.Theme.secondary; textFormat: Text.PlainText; font.pixelSize: Design.Theme.captionSize }
    Text { Layout.fillWidth: true; text: root.item.title || ""; color: Design.Theme.text; textFormat: Text.PlainText; wrapMode: Text.Wrap; font.pixelSize: Design.Theme.displaySize; font.weight: Font.DemiBold }
    Text { Layout.fillWidth: true; text: (root.item.statusLabel || "") + " · " + (root.item.updated || ""); color: Design.Theme.secondary; textFormat: Text.PlainText; font.pixelSize: Design.Theme.captionSize }
    ScrollView {
        Layout.fillWidth: true; Layout.fillHeight: true; clip: true
        TextArea { text: root.item.description || ""; readOnly: true; selectByMouse: true; textFormat: TextEdit.PlainText; wrapMode: TextEdit.Wrap; color: Design.Theme.text; background: Item {} }
    }
    Text { visible: !!text; text: root.translate(root.notice || root.item.workflowError || ""); Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; color: Design.Theme.warning }
    RowLayout {
        Layout.fillWidth: true
        Design.DialogAction { text: Design.UiText.get("编辑工单"); enabled: !!root.item.version && !root.remote.busy && !root.remote.uncertain; onClicked: {editor.version=root.item.version;editor.url=root.item.url;titleInput.text=root.item.title;descriptionInput.text=root.item.description;replaceRich.checked=false;editor.open()} }
        Design.DialogSelect { id: workflow; Layout.fillWidth: true; model: (root.item.workflow || []).map(row=>root.item.kind<=2?Design.UiText.get(row.id==="open"?"打开":"关闭"):row.label); enabled: !root.remote.busy && !root.remote.uncertain }
        Design.DialogAction { text: Design.UiText.get("更新状态…"); enabled: workflow.currentIndex>=0 && !root.remote.busy && !root.remote.uncertain; onClicked: {const option=root.item.workflow[workflow.currentIndex];confirm.version=root.item.version;confirm.stateId=option.id;confirm.message=Design.UiText.get("将远端工单状态更新为：")+option.label;confirm.open()} }
    }
    Item {
        visible: false
        Design.WorkbenchDialog {
            id: editor
            property string version: ""; property string url: ""
            parent: Overlay.overlay; anchors.centerIn: parent; modal: true; sizeClass: Design.WorkbenchDialog.Wide
            title: Design.UiText.get("编辑远端工单"); standardButtons: Dialog.NoButton
            contentItem: ColumnLayout {
                spacing: 12
                Design.DialogInput { id: titleInput; objectName: "remoteIssueTitle"; Layout.fillWidth: true; maximumLength: 512; placeholderText: Design.UiText.get("标题") }
                Design.DialogTextArea { id: descriptionInput; objectName: "remoteIssueDescription"; Layout.fillWidth: true; Layout.preferredHeight: Math.min(300,editor.maximumBodyHeight*0.5) }
                Text { Layout.fillWidth: true; text: Design.UiText.get("保存会修改远端。写入前核对版本，成功后读取确认；网络异常不会自动重试。"); color: Design.Theme.secondary; wrapMode: Text.Wrap }
                Design.DialogAction { id: replaceRich; checkable: true; checked: false; primary: checked; visible: !!root.item.structuredDescription; text: Design.UiText.get("确认将Jira描述替换为纯文本段落（不保留原富文本格式）") }
                Text { visible: !!text; Layout.fillWidth: true; text: root.translate(root.remote.error); color: Design.Theme.warning; wrapMode: Text.Wrap; textFormat: Text.PlainText }
                Design.WorkbenchDialogActions { Layout.fillWidth: true; primaryText: "保存到远端"; primaryEnabled: !!titleInput.text.trim() && descriptionInput.text.length<=65536 && !root.remote.busy && !root.remote.uncertain; onCancelled: editor.close(); onPrimaryRequested: if(editor.url===root.item.url && root.remote.edit(editor.version,titleInput.text,descriptionInput.text,replaceRich.checked))editor.close() }
            }
        }
        Design.WorkbenchConfirmDialog {
            id: confirm; property string version: ""; property string stateId: ""
            title: Design.UiText.get("确认更新远端状态？"); contextText: root.item.url || ""; primaryText: "更新状态"
            onPrimaryRequested: if(root.remote.transition(version,stateId))accept()
        }
    }
}
