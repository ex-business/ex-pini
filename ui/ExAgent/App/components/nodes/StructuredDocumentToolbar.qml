pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
ColumnLayout {
    id: root
    required property EditorDocument document
    property bool busy: false
    onDocumentChanged: if(decision)decision.close()
    spacing: 4
    RowLayout {
        Layout.fillWidth: true; Layout.leftMargin: 10; Layout.rightMargin: 10; spacing: 6
        Text { Layout.fillWidth: true; text: root.document ? Design.UiText.get(root.document.state===EditorDocument.Conflict?"磁盘版本已变化":root.document.state===EditorDocument.Modified?"未保存":"已保存") : ""; color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize }
        Design.IconButton { iconName: "back"; tooltip: Design.UiText.get("撤销"); enabled: !!root.document && root.document.undoAvailable && !root.busy; onClicked: root.document.undo() }
        Design.IconButton { iconName: "right"; tooltip: Design.UiText.get("重做"); enabled: !!root.document && root.document.redoAvailable && !root.busy; onClicked: root.document.redo() }
        Design.IconButton { iconName: "refresh"; tooltip: Design.UiText.get("重新载入"); enabled: !!root.document && !root.busy; onClicked: { if(root.document.state===EditorDocument.Clean)root.document.reload();else root.confirm(false) } }
        Design.DialogAction { text: Design.UiText.get("覆盖保存…"); visible: !!root.document && root.document.state===EditorDocument.Conflict; enabled: !root.busy; onClicked: root.confirm(true) }
        Design.DialogAction { text: Design.UiText.get("保存"); primary: true; enabled: !!root.document && root.document.editable && root.document.state!==EditorDocument.Conflict && !root.busy; onClicked: root.document.save() }
    }
    Text { visible: !!text; Layout.fillWidth: true; Layout.leftMargin: 10; Layout.rightMargin: 10; text: root.document ? Design.UiText.get(root.document.error || root.document.reason) : ""; textFormat: Text.PlainText; wrapMode: Text.Wrap; color: Design.Theme.warning; font.pixelSize: Design.Theme.captionSize }
    function confirm(overwrite){decision.targetDocument=document;decision.overwrite=overwrite;decision.open()}
    Design.WorkbenchConfirmDialog {
        id: decision
        property EditorDocument targetDocument
        property bool overwrite: false
        title: Design.UiText.get(overwrite?"覆盖磁盘文件？":"重新载入磁盘文件？")
        message: Design.UiText.get(overwrite?"当前编辑内容将替换磁盘版本。":"磁盘版本将替换当前编辑内容，撤销记录会重置。")
        contextText: targetDocument?targetDocument.path:""
        detail: targetDocument?targetDocument.error:""; detailIsError: !!detail
        destructive: true; primaryText: overwrite?"覆盖保存":"重新载入"
        onPrimaryRequested: if(targetDocument && (overwrite?targetDocument.save(true):targetDocument.reload()))accept()
    }
}
