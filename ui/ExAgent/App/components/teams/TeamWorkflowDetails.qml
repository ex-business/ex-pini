pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "TeamWorkflowPresentation.js" as Presentation

Design.WorkbenchDialog {
    id: dialog
    required property var runtime
    property string workflow: ""
    property string expanded: ""
    readonly property var details: {
        const revision = runtime ? runtime.data.revision : 0;
        return runtime && workflow ? runtime.workflowDetails(workflow) : ({});
    }
    title: Design.UiText.get("执行批次详情")
    sizeClass: WorkbenchDialog.Wide
    modal: true
    anchors.centerIn: Overlay.overlay
    function show(id, task) {
        workflow = id;
        // 阶段入口只展开本批次中真实存在的任务，普通批次入口仍保持全部收起。
        expanded = (details.tasks || []).some(row => row.id === task) ? task : "";
        open();
        const requestedWorkflow = workflow;
        const requestedTask = expanded;
        Qt.callLater(() => {
            if (!visible || workflow !== requestedWorkflow || expanded !== requestedTask) return;
            const index = (details.tasks || []).findIndex(row => row.id === requestedTask);
            if (index >= 0) tasks.positionViewAtIndex(index, ListView.Beginning);
        });
    }
    contentItem: ColumnLayout {
        spacing: 10
        Design.InterfaceLabel {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: dialog.details.title || Design.UiText.get("执行批次不存在。")
            color: Design.Theme.text
            font.bold: true
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: Design.UiText.get(Presentation.state(dialog.details.state))
            color: Design.Theme.secondary
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: Design.UiText.get("暂停仅阻止新派发，已开始任务继续对账；取消会请求停止，确认结束前保留占用和结果。")
            color: Design.Theme.secondary
        }
        Design.InterfaceLabel {
            visible: !!dialog.details.detail
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: dialog.details.detail || ""
            color: Design.Theme.warning
        }
        Flow {
            Layout.fillWidth: true
            spacing: 6
            Repeater {
                model: dialog.details.related || []
                delegate: Design.DialogAction {
                    required property var modelData
                    text: Design.UiText.get(["原始批次", "后续批次", "只读规划"][modelData.relation]) + " · " + modelData.id.slice(0, 8)
                    onClicked: dialog.show(modelData.id)
                    ToolTip.visible: hovered
                    ToolTip.text: modelData.title
                }
            }
        }
        ListView {
            id: tasks
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            reuseItems: true
            spacing: 16
            model: dialog.details.tasks || []
            delegate: ColumnLayout {
                id: row
                required property var modelData
                readonly property var full: dialog.expanded === modelData.id ? ((dialog.runtime.data.tasks || []).find(t => t.id === modelData.id) || {}) : ({})
                width: tasks.width
                spacing: 5
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    text: row.modelData.title + " · " + Design.UiText.get(Presentation.taskState(row.modelData.state))
                    color: Design.Theme.text
                    font.bold: true
                }
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    text: Design.UiText.get("前置任务") + " · " + (row.modelData.dependencies.map(id => ((dialog.details.tasks || []).find(t => t.id === id) || {}).title || id).join("、") || Design.UiText.get("无"))
                    color: Design.Theme.secondary
                }
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    text: Design.UiText.get("任职") + " · " + row.modelData.assignment.slice(0, 8) + " · " + Design.UiText.get("工作区") + " · " + row.modelData.workspace.slice(0, 8)
                    color: Design.Theme.secondary
                }
                Design.InterfaceLabel {
                    visible: !!row.modelData.reviewFeedback
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    text: Design.UiText.get("返工意见") + " · " + (row.modelData.reviewFeedback || "")
                    color: Design.Theme.secondary
                }
                Design.DialogAction {
                    text: Design.UiText.get(dialog.expanded === row.modelData.id ? "收起任务结果" : "查看任务结果")
                    Accessible.name: text + " · " + row.modelData.id.slice(0, 8)
                    onClicked: dialog.expanded = dialog.expanded === row.modelData.id ? "" : row.modelData.id
                }
                ScrollView {
                    id: resultView
                    visible: dialog.expanded === row.modelData.id
                    Layout.fillWidth: true
                    Layout.preferredHeight: visible ? (row.full.result ? 160 : 48) : 0
                    contentWidth: availableWidth
                    clip: true
                    TextArea {
                        readOnly: true
                        selectByMouse: true
                        textFormat: TextEdit.PlainText
                        wrapMode: TextEdit.Wrap
                        text: resultView.visible ? (row.full.result || Design.UiText.get("暂无任务结果")) : ""
                        color: Design.Theme.text
                        background: Rectangle {
                            radius: Design.Theme.controlRadius
                            color: dialog.palette.base
                        }
                    }
                }
            }
            ScrollBar.vertical: ScrollBar {}
        }
    }
    footer: Design.WorkbenchDialogActions {
        primaryText: Design.UiText.get("完成")
        onPrimaryRequested: dialog.close()
        onCancelled: dialog.close()
    }
}
