pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Pane {
    id:root
    required property var employees
    property bool configurationReady:false
    signal selected(string member)
    signal configurationRequested()
    signal closeRequested()
    padding:16
    background:Rectangle {color:Design.Theme.sidebar}
    contentItem:ColumnLayout {
        spacing:16
        Design.ConversationContextHeading {Layout.fillWidth:true;title:Design.UiText.get("团队成员");onCloseRequested:root.closeRequested()}
        ScrollView {
            id:list;Layout.fillWidth:true;Layout.fillHeight:true;contentWidth:availableWidth;clip:true
            ColumnLayout {width:list.availableWidth;spacing:12
                Repeater {model:root.employees
                    delegate:ItemDelegate {
                        id:entry
                        required property var modelData
                        Layout.fillWidth:true;padding:8
                        Accessible.name:Design.UiText.get("查看数字员工")+" · "+modelData.name
                        background:Rectangle {radius:Design.Theme.controlRadius;color:entry.hovered||entry.visualFocus?Design.Theme.hover:"transparent";border.color:entry.visualFocus?Design.Theme.accent:"transparent"}
                        contentItem:ColumnLayout {
                            spacing:8
                            Design.EmployeeIdentity {Layout.fillWidth:true;name:entry.modelData.name;position:entry.modelData.position}
                            Label {
                                Layout.fillWidth:true
                                text:entry.modelData.active>0?Design.UiText.get("执行中")+" · "+entry.modelData.active:entry.modelData.latestTitle || Design.UiText.get("暂无工作记录")
                                textFormat:Text.PlainText;elide:Text.ElideRight
                                font.pixelSize:12;color:Design.Theme.secondary
                            }
                        }
                        onClicked:root.selected(modelData.id)
                    }
                }
            }
        }
        Design.DialogAction {Layout.fillWidth:true;text:Design.UiText.get("讨论团队配置");enabled:root.configurationReady;onClicked:root.configurationRequested()}
    }
}
