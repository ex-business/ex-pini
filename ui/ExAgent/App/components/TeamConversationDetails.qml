pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Pane {
    id:root
    required property var employees
    signal selected(string member)
    signal configurationRequested()
    padding:16
    background:Rectangle {color:Design.Theme.sidebar}
    contentItem:ColumnLayout {
        spacing:16
        Label {text:Design.UiText.get("团队成员");color:Design.Theme.text;font.pixelSize:14;font.weight:Font.Medium}
        ScrollView {
            id:list;Layout.fillWidth:true;Layout.fillHeight:true;contentWidth:availableWidth;clip:true
            ColumnLayout {width:list.availableWidth;spacing:12
                Repeater {model:root.employees
                    delegate:Design.DialogAction {
                        required property var modelData
                        Layout.fillWidth:true;quiet:true
                        text:modelData.name+" · "+modelData.position
                        Accessible.name:Design.UiText.get("查看数字员工")+" · "+modelData.name
                        onClicked:root.selected(modelData.id)
                    }
                }
            }
        }
        Design.DialogAction {Layout.fillWidth:true;text:Design.UiText.get("管理团队");onClicked:root.configurationRequested()}
    }
}
