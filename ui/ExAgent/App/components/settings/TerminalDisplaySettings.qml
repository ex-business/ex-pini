pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
// 恢复默认仅修改草稿，保存后才发布；取消保留当前终端显示。
Design.WorkbenchDialog {
        id: displayDialog
        modal: true
        darkSurface: true
        title: "终端显示"
        sizeClass: Design.WorkbenchDialog.Compact
        anchors.centerIn: parent
        footer: Design.WorkbenchDialogActions {
            primaryText: "保存"
            onCancelled: displayDialog.reject()
            onPrimaryRequested: { const error=TerminalPreferences.saveFontSize(fontSize.value); if(error) displayError.sourceText=error; else displayDialog.accept() }
        }
        onOpened: { fontSize.value=TerminalPreferences.values.fontSize; displayError.sourceText="" }
        contentItem: ColumnLayout {
            spacing: 12
            RowLayout {
                Layout.fillWidth: true
                Design.InterfaceLabel { Layout.fillWidth: true; text: Design.UiText.get("终端字号")+" · "+fontSize.value+" px" }
                Design.DialogAction { text: Design.UiText.get("恢复默认"); onClicked: fontSize.value=14 }
            }
            Slider { id: fontSize; Layout.fillWidth: true; from: 10; to: 24; stepSize: 1; Accessible.name: Design.UiText.get("终端字号") }
            Design.InterfaceLabel { Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("保存后同步终端网格尺寸，运行中的进程继续执行。"); color: displayDialog.surfaceTokens.panelPlaceholderText }
            Design.InterfaceLabel { id: displayError; property string sourceText: ""; text: Design.UiText.get(sourceText); Layout.fillWidth: true; wrapMode: Text.Wrap; visible: !!text }
            Item { Layout.fillHeight: true; Layout.minimumHeight: 0 }
        }
    }
