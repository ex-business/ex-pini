pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

Design.WorkbenchDialog {
    id: panel
    required property NotificationCenter center
    property var terminalRows: []
    required property ChatController controller
    required property bool writable
    signal visit(var entry)
    property bool unavailable: false
    property bool settingsPage: false
    function begin() { unavailable=false; settingsPage=false; open() }
    parent: Overlay.overlay; anchors.centerIn: Overlay.overlay; modal: true
    title: settingsPage ? "通知设置" : "通知"
    sizeClass: Design.WorkbenchDialog.Wide
    height: Math.min(420,parent.height-32)
    standardButtons: Dialog.Close
    contentItem: ColumnLayout {
        RowLayout {
            Design.DialogAction { text: Design.UiText.get("收件箱") + " (" + feed.unreadCount + ")"; primary: !panel.settingsPage; onClicked: panel.settingsPage=false }
            Design.DialogAction { text: Design.UiText.get("通知设置"); primary: panel.settingsPage; onClicked: panel.settingsPage=true }
        }
        Design.InterfaceLabel { visible: panel.unavailable; text: Design.UiText.get("通知目标当前不可用"); color: Design.Theme.warning }
        Design.NotificationFeed {
            id: feed
            visible:!panel.settingsPage;Layout.fillWidth:true;Layout.fillHeight:true
            terminalRows:panel.terminalRows
            center:panel.center;controller:panel.controller;writable:panel.writable
            onVisit:entry=>panel.visit(entry)
        }
        ColumnLayout {
            visible: panel.settingsPage; Layout.fillWidth: true; Layout.fillHeight: true
            Repeater {
                model: [{key:"attention",title:"等待人工处理"}, {key:"outcomes",title:"运行结束"},
                    {key:"badge",title:"应用未读角标"}, {key:"desktop",title:"系统通知"}, {key:"sound",title:"系统通知声音"}]
                delegate: RowLayout {
                    id: setting
                    required property var modelData
                    Layout.fillWidth: true
                    Design.InterfaceLabel { text: Design.UiText.get(setting.modelData.title); Layout.fillWidth: true }
                    Design.DialogAction {
                        enabled: panel.writable && (setting.modelData.key !== "desktop" || panel.center.nativeAvailable) &&
                            (setting.modelData.key !== "sound" || panel.center.desktop && panel.center.nativeAvailable)
                        text: Design.UiText.get(panel.center[setting.modelData.key] ? "已开启" : "已关闭")
                        Accessible.name: Design.UiText.get(setting.modelData.title)+" "+text
                        onClicked: panel.center[setting.modelData.key]=!panel.center[setting.modelData.key]
                    }
                }
            }
            Design.InterfaceLabel { Layout.fillWidth: true; visible: !!text; wrapMode: Text.Wrap; color: Design.Theme.warning
                text: Design.UiText.get(panel.center.deliveryError) }
            Item { Layout.fillHeight: true }
        }
    }
}
