pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Pane {
    id:root
    required property var employees
    required property var projects
    signal projectRequested(string project)
    property bool configurationReady:false
    signal selected(string member)
    signal configurationRequested()
    signal closeRequested()
    padding:16
    background:Rectangle {color:Design.Theme.sidebar}
    contentItem:ColumnLayout {
        spacing:16
        Design.ConversationContextHeading {Layout.fillWidth:true;title:Design.UiText.get("团队动态");onCloseRequested:root.closeRequested()}
        ScrollView {
            id:list;Layout.fillWidth:true;Layout.fillHeight:true;contentWidth:availableWidth;clip:true
            ColumnLayout {width:list.availableWidth;spacing:12
                Design.InterfaceLabel {
                    visible:root.employees.length===0
                    text:Design.UiText.get("还没有数字员工")
                    font.pixelSize:Design.Theme.bodySize;color:Design.Theme.secondary
                }
                Repeater {model:root.employees
                    delegate:ItemDelegate {
                        id:entry
                        required property var modelData
                        Layout.fillWidth:true;padding:8
                        Accessible.name:Design.UiText.get("查看数字员工")+" · "+modelData.name
                        background:Rectangle {radius:Design.Theme.controlRadius;color:entry.hovered||entry.visualFocus?Design.Theme.hover:"transparent";border.color:entry.visualFocus?Design.Theme.accent:"transparent"}
                        contentItem:ColumnLayout {
                            spacing:8
                            // 右侧按工作内容展示，姓名与状态作为来源，左侧保留完整人员树。
                            Design.InterfaceLabel {
                                Layout.fillWidth:true; font.pixelSize:Design.Theme.bodySize
                                text:entry.modelData.latestTitle || entry.modelData.name
                                textFormat:Text.PlainText;elide:Text.ElideRight;color:Design.Theme.text
                                ToolTip.visible: truncated && entry.hovered
                                ToolTip.text: "<span>" + text.replace(/&/g,"&amp;").replace(/</g,"&lt;") + "</span>"
                            }
                            Design.InterfaceLabel {
                                Layout.fillWidth:true
                                text:[entry.modelData.latestTitle ? entry.modelData.name : "",entry.modelData.active>0?Design.UiText.get("执行中")+" · "+entry.modelData.active:entry.modelData.latestTitle ? "" : Design.UiText.get("暂无工作记录")].filter(Boolean).join(" · ")
                                textFormat:Text.PlainText;elide:Text.ElideRight
                                font.pixelSize:Design.Theme.captionSize;color:Design.Theme.secondary
                            }
                        }
                        onClicked:root.selected(modelData.id)
                    }
                }
                Design.InterfaceLabel {
                    Layout.topMargin:8
                    text:Design.UiText.get("关联项目")
                    font.pixelSize:Design.Theme.bodySize;font.weight:Font.Medium;color:Design.Theme.text
                }
                Design.InterfaceLabel {
                    visible:!root.projects.length
                    Layout.fillWidth:true;wrapMode:Text.Wrap
                    text:Design.UiText.get("当前范围暂无可见关联项目")
                    color:Design.Theme.secondary;font.pixelSize:Design.Theme.captionSize
                }
                // 仅显示当前项目目录可见的绑定。打开项目沿用工作台导航，不从绑定状态授予权限。
                Repeater {
                    model:root.projects
                    delegate:Design.ConversationRelatedItem {
                        required property var modelData
                        Layout.fillWidth:true
                        text:modelData.name
                        caption:Design.UiText.get(modelData.state===1?"按项目授权访问":"未启用")
                        enabled:modelData.state===1
                        onClicked:root.projectRequested(modelData.id)
                    }
                }
            }
        }
        Design.DialogAction {Layout.fillWidth:true;text:Design.UiText.get("讨论团队配置");visible:root.configurationReady;onClicked:root.configurationRequested()}
    }
}
