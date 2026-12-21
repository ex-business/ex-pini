pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Design.WorkbenchDialog {
    id: dialog
    required property var runtime
    property var record: ({})
    property int section: 1 // 1错误、2历史，仅为页面显示选择。
    signal inspectRequested(string workflow)
    title: Design.UiText.get(section === 1 ? "错误记录" : "执行历史")
    sizeClass: Design.WorkbenchDialog.Wide
    modal: true; anchors.centerIn: Overlay.overlay
    function show(value, page) { record = value; section = page; open() }
    contentItem: ScrollView {
        id: body; contentWidth: availableWidth; clip: true
        Design.ProjectTaskHistory { width: body.availableWidth; record: dialog.record; runtime: dialog.runtime; section: dialog.section; onInspectRequested: workflow => dialog.inspectRequested(workflow) }
    }
    footer: Design.WorkbenchDialogActions { primaryText: Design.UiText.get("完成"); onPrimaryRequested: dialog.close(); onCancelled: dialog.close() }
}
