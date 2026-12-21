pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Design.WorkbenchDialog {
    id: dialog
    required property var runtime
    signal reviewSaved(string task)
    property string taskId: ""
    property string error: ""
    title: Design.UiText.get("要求返工")
    sizeClass: WorkbenchDialog.Normal
    anchors.centerIn: Overlay.overlay
    modal: true
    function review(id) {
        taskId = id;
        feedback.text = "";
        error = "";
        open();
    }
    contentItem: ColumnLayout {
        Design.InterfaceLabel {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: Design.UiText.get("填写需修正的问题。已启用的自动重规划会引用这些意见；原批次和原结果保留。")
            color: Design.Theme.secondary
        }
        Design.DialogTextArea {
            id: feedback
            Layout.fillWidth: true
            Layout.preferredHeight: 160
            placeholderText: Design.UiText.get("返工意见")
            Accessible.name: placeholderText
        }
        Design.InterfaceLabel {
            visible: !!dialog.error
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: Design.UiText.get(dialog.error)
            color: Design.Theme.warning
        }
    }
    footer: Design.WorkbenchDialogActions {
        primaryText: Design.UiText.get("确认返工")
        primaryEnabled: !!feedback.text.trim()
        onPrimaryRequested: {
            if (dialog.runtime.requestChanges(dialog.taskId, feedback.text)) {
                dialog.reviewSaved(dialog.taskId);
                dialog.close();
            }
            else
                dialog.error = dialog.runtime.error;
        }
        onCancelled: dialog.close()
    }
}
