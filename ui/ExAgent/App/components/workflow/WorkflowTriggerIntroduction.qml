pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ScrollView {
    id:root
    signal configureRequested(string text)
    contentWidth:availableWidth
    clip:true
    ColumnLayout {
        width:root.availableWidth
        spacing:16
        Design.InterfaceLabel {Layout.fillWidth:true;text:Design.UiText.get("流程助手");font.pixelSize:Design.Theme.bodySize;font.weight:Font.Medium;color:Design.Theme.text}
        Design.InterfaceLabel {Layout.fillWidth:true;text:Design.UiText.get("一个流程可以配置多个触发器。先通过聊天说明来源、项目和处理目标，再核对结构化规则。保存草稿不会启动监听。");wrapMode:Text.Wrap;font.pixelSize:Design.Theme.bodySize;color:Design.Theme.secondary}
        Repeater {
            model:[
                {title:"人工发起",detail:"描述目标，选择项目、输入和流程版本。"},
                {title:"消息触发",detail:"连接器接收消息，按业务对象关联会话。"},
                {title:"定时触发",detail:"明确时区、周期和错过执行的处理。"},
                {title:"系统事件",detail:"Git、工单和文件变更按资源范围匹配。"},
                {title:"条件触发",detail:"阈值、观察窗口、冷却和恢复规则。"},
                {title:"员工委派",detail:"核对发起身份、目标员工和上下文范围。"}
            ]
            delegate:Button {
                id:entry
                required property var modelData
                Layout.fillWidth:true
                implicitHeight:Math.max(64,contentItem.implicitHeight+24)
                padding:12
                // 整行只暴露一个操作，键盘和辅助功能与鼠标一样只追加草稿。
                focusPolicy:Qt.StrongFocus
                Accessible.role:Accessible.Button
                Accessible.name:Design.UiText.get(modelData.title)
                Accessible.description:Design.UiText.get(modelData.detail)
                Accessible.onPressAction:if(enabled) clicked()
                // 松开回车后再把焦点交给输入框，防止长按的重复事件发送草稿。
                property int activationKey:0
                onActiveFocusChanged:if(!activeFocus) activationKey=0
                Keys.onPressed:event=>{
                    if(event.key!==Qt.Key_Return && event.key!==Qt.Key_Enter) return
                    event.accepted=true
                    if(!event.isAutoRepeat) activationKey=event.key
                }
                Keys.onReleased:event=>{
                    if(event.key!==Qt.Key_Return && event.key!==Qt.Key_Enter) return
                    event.accepted=true
                    if(event.isAutoRepeat || activationKey!==event.key) return
                    activationKey=0
                    if(enabled && activeFocus) clicked()
                }
                background:Rectangle {radius:Design.Theme.controlRadius;color:entry.hovered||entry.activeFocus?Design.Theme.sidebar:"transparent";border.width:entry.activeFocus?1:0;border.color:Design.Theme.accent}
                contentItem:RowLayout {
                    spacing:16
                    ColumnLayout {
                        Layout.fillWidth:true;spacing:8
                        Design.InterfaceLabel {Accessible.ignored:true;Layout.fillWidth:true;text:Design.UiText.get(entry.modelData.title);font.pixelSize:Design.Theme.bodySize;font.weight:Font.Medium;color:Design.Theme.text;wrapMode:Text.Wrap}
                        Design.InterfaceLabel {Accessible.ignored:true;Layout.fillWidth:true;text:Design.UiText.get(entry.modelData.detail);font.pixelSize:Design.Theme.captionSize;color:Design.Theme.secondary;wrapMode:Text.Wrap}
                    }
                    Design.Icon {name:"chevron-right";implicitWidth:16;implicitHeight:16;color:Design.Theme.secondary}
                }
                onClicked:root.configureRequested(Design.UiText.get("我想配置")+Design.UiText.get(modelData.title)+"。")
            }
        }
    }
}
