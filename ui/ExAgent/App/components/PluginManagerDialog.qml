pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.Chat
import ExAgent.App as Design

// 兼容已有弹框入口；日常插件管理直接使用设置页内的同一Pane。
Design.WorkbenchDialog {
    id: panel
    required property QtObject controller
    title: "插件管理"
    sizeClass: WorkbenchDialog.Wide
    modal: true
    anchors.centerIn: Overlay.overlay
    standardButtons: Dialog.Close
    signal configureRequested(string route)
    function begin() { pane.begin(); open() }
    contentItem: Design.PluginManagerPane {
        id: pane
        controller: panel.controller
        onConfigureRequested: route => {panel.close();panel.configureRequested(route)}
    }
}
