pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Pane {
    id:root
    required property var controller
    required property var record
    required property string projectId
    signal routingRequested()
    property bool triggerEnabled: false
    property bool designEnabled: true
    signal designRequested()
    signal closeRequested()
    padding:16
    background:Rectangle {color:Design.Theme.sidebar}
    contentItem:ColumnLayout {
        spacing:16
        Design.ConversationContextHeading {Layout.fillWidth:true;title:Design.UiText.get("流程上下文");onCloseRequested:root.closeRequested()}
        Design.ProjectContextSummary {Layout.fillWidth:true;runtime:root.controller.teamRuntime;projectId:root.projectId;onEditRequested:root.routingRequested()}
        Label {Layout.fillWidth:true;text:root.record.graph?.name || Design.UiText.get("项目流程");textFormat:Text.PlainText;wrapMode:Text.Wrap;color:Design.Theme.text}
        Label {Layout.fillWidth:true;text:Design.UiText.get("已发布版本")+" · "+(root.record.versions?.length || 0);color:Design.Theme.secondary;font.pixelSize:12;wrapMode:Text.Wrap}
        Label {Layout.fillWidth:true;text:Design.UiText.get("运行固定版本；配置变更不扩大权限，不影响原回合。");color:Design.Theme.secondary;font.pixelSize:12;wrapMode:Text.Wrap}
        Design.DialogAction {visible: root.width < 250;Layout.fillWidth:true;text:Design.UiText.get("展开流程图");enabled:root.designEnabled;onClicked:root.designRequested()}
        Label {
            visible: !root.triggerEnabled
            Layout.fillWidth: true
            text: Design.UiText.get("配置触发器请先选择已授权的数字员工。")
            wrapMode: Text.Wrap
            font.pixelSize: 12
            color: Design.Theme.secondary
        }
        Item { visible: !root.triggerEnabled; Layout.fillHeight: true }
        ScrollView {
            visible: root.triggerEnabled
            id:triggerScroll
            Layout.fillWidth:true;Layout.fillHeight:true;contentWidth:availableWidth;clip:true
            Design.WorkflowTriggerSummary {
                width:triggerScroll.availableWidth
                controller:root.controller
                onConfigureRequested:text=>{if (!root.triggerEnabled) return; root.controller.draft=root.controller.draft+(root.controller.draft.length?"\n":"")+text}
            }
        }
    }
}
