pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 员工属性只展示当前授权上下文，配置意见回到员工会话，不直接修改团队或派发任务。
Pane {
    id:root
    required property var runtime
    property var employee:({})
    property var context:({})
    property bool configurationReady:false
    signal configurationRequested()
    signal closeRequested()
    padding:16
    background:Rectangle {color:Design.Theme.sidebar}
    contentItem:ScrollView {
        id:scroller
        clip:true;contentWidth:availableWidth
        ColumnLayout {
        width:scroller.availableWidth
        spacing:20
        Design.ConversationContextHeading {Layout.fillWidth:true;title:Design.UiText.get("员工属性");onCloseRequested:root.closeRequested()}
        ColumnLayout {
            Layout.fillWidth:true;spacing:10
            Design.InterfaceLabel {text:Design.UiText.get("默认模型与 Skill");font.pixelSize:Design.Theme.captionSize;color:Design.Theme.secondary}
            Design.InterfaceLabel {Layout.fillWidth:true;text:root.context.model || Design.UiText.get("选择任职后显示模型");textFormat:Text.PlainText;wrapMode:Text.Wrap;color:Design.Theme.text;font.pixelSize:Design.Theme.bodySize}
            Design.InterfaceLabel {visible:!!root.context.model;text:(root.context.skillCount||0)+" Skill";color:Design.Theme.secondary;font.pixelSize:Design.Theme.captionSize}
            Design.InterfaceLabel {visible:!!root.context.model;Layout.fillWidth:true;text:Design.UiText.get("当前范围记忆")+" · "+(root.context.memoryCount||0);color:Design.Theme.secondary;font.pixelSize:Design.Theme.captionSize}
            Design.InterfaceLabel {visible:!!root.context.configurationError;Layout.fillWidth:true;text:Design.UiText.error(root.context.configurationError||"");wrapMode:Text.Wrap;color:Design.Theme.warning;font.pixelSize:Design.Theme.captionSize}
            Design.DialogAction {
                id:configure;Layout.fillWidth:true;text:Design.UiText.get("配置 Skill 与记忆");quiet:true
                enabled:root.configurationReady
                background:Rectangle {radius:Design.Theme.controlRadius;color:configure.hovered?Design.Theme.hover:"transparent";border.color:configure.visualFocus?Design.Theme.accent:Design.Theme.border}
                onClicked:root.configurationRequested()
            }
        }
        ColumnLayout {
            Layout.fillWidth:true;spacing:10
            Design.InterfaceLabel {text:Design.UiText.get("团队任职");font.pixelSize:Design.Theme.captionSize;color:Design.Theme.secondary}
            Design.InterfaceLabel {Layout.fillWidth:true;text:[root.employee.teamName,root.employee.position].filter(Boolean).join(" · ");textFormat:Text.PlainText;wrapMode:Text.Wrap;color:Design.Theme.text;font.pixelSize:Design.Theme.bodySize}
            Design.InterfaceLabel {Layout.fillWidth:true;text:Design.UiText.get("参与任务")+" · "+(root.employee.count||0);color:Design.Theme.secondary;font.pixelSize:Design.Theme.captionSize}
        }
        Design.ManagerProfileEditor { Layout.fillWidth:true; runtime:root.runtime; employee:root.employee }
        Design.DialogAction {
            id:explanation
            text:Design.UiText.get(checked?"收起说明":"查看说明")
            checkable:true
            checked:false
        }
        Design.InterfaceLabel {
            visible:explanation.checked
            Layout.fillWidth:true;wrapMode:Text.Wrap
            text:Design.UiText.get("仅保存明确范围的员工技能与记忆；不扩大权限，不修改已有任务。")
            color:Design.Theme.secondary;font.pixelSize:Design.Theme.captionSize
        }
        }
    }
}
