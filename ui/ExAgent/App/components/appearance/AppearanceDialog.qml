pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

// 兼容旧调用方；设置页与弹框共用同一份内容和即时保存逻辑。
Design.WorkbenchDialog {
    id: dialog
    title: "外观设置"
    property alias advancedExpanded: pane.advancedExpanded
    onOpened: pane.advancedExpanded = false
    sizeClass: Design.WorkbenchDialog.Wide
    modal: true; parent: Overlay.overlay; anchors.centerIn: Overlay.overlay
    standardButtons: Dialog.Close
    contentItem: Design.AppearanceSettingsPane { id: pane; maximumHeight: dialog.maximumBodyHeight }
}
