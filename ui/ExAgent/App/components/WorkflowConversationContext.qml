pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Pane {
    id:root
    required property var record
    signal designRequested()
    padding:16
    background:Rectangle {color:Design.Theme.sidebar}
    contentItem:ColumnLayout {
        spacing:16
        Label {text:Design.UiText.get("流程上下文");color:Design.Theme.text;font.pixelSize:14;font.weight:Font.Medium}
        Label {Layout.fillWidth:true;text:root.record.graph?.name || Design.UiText.get("项目流程");textFormat:Text.PlainText;wrapMode:Text.Wrap;color:Design.Theme.text}
        Label {Layout.fillWidth:true;text:Design.UiText.get("已发布版本")+" · "+(root.record.versions?.length || 0);color:Design.Theme.secondary;font.pixelSize:12;wrapMode:Text.Wrap}
        Label {Layout.fillWidth:true;text:Design.UiText.get("运行固定版本；配置变更不扩大权限，不影响原回合。");color:Design.Theme.secondary;font.pixelSize:12;wrapMode:Text.Wrap}
        Design.DialogAction {Layout.fillWidth:true;text:Design.UiText.get("展开流程图");onClicked:root.designRequested()}
        Item {Layout.fillHeight:true}
    }
}
