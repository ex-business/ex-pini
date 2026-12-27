pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ScrollView {
    id: pane
    required property var host
    property real maximumHeight: height
    signal arrangingRequested
    clip: true
    contentWidth: availableWidth
    implicitHeight: Math.min(content.implicitHeight, pane.maximumHeight)
    ColumnLayout {
        id: content
        width: parent.width
        spacing: 12
        Design.InterfaceLabel {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: Design.UiText.get("覆盖顺序：当前工作区布局 → 全局默认布局 → 内置布局。移动和显隐会自动保存到当前工作区。")
            color: Design.Theme.secondary
        }
        Design.InterfaceLabel {
            text: Design.UiText.get("布局预设")
            font.weight: Font.Medium
        }
        Flow {
            Layout.fillWidth: true
            spacing: 12
            Repeater {
                model: [
                    {
                        id: 0,
                        title: "标准三栏"
                    },
                    {
                        id: 1,
                        title: "专注项目"
                    },
                    {
                        id: 2,
                        title: "工作台与文件并排"
                    }
                ]
                delegate: AbstractButton {
                    id: option
                    required property var modelData
                    width: 176
                    height: 92
                    hoverEnabled: true
                    Accessible.name: Design.UiText.get(modelData.title)
                    onClicked: pane.host.applyPreset(modelData.id)
                    background: Rectangle {
                        color: option.hovered ? Design.Theme.hover : Design.Theme.surface
                        border.color: option.visualFocus ? Design.Theme.accent : Design.Theme.border
                        radius: Design.Theme.controlRadius
                    }
                    contentItem: Item {
                        Row {
                            x: 12
                            y: 12
                            width: 152
                            height: 36
                            spacing: 4
                            Rectangle {
                                visible: option.modelData.id === 0
                                width: 28
                                height: 36
                                color: Design.Theme.selected
                                radius: 2
                            }
                            Rectangle {
                                width: option.modelData.id === 1 ? 152 : option.modelData.id === 0 ? 68 : 92
                                height: 36
                                color: Design.Theme.background
                                border.color: Design.Theme.border
                                radius: 2
                            }
                            Rectangle {
                                visible: option.modelData.id !== 1
                                width: option.modelData.id === 0 ? 48 : 56
                                height: 36
                                color: Design.Theme.selected
                                radius: 2
                            }
                        }
                        Design.InterfaceLabel {
                            x: 12
                            y: 60
                            text: Design.UiText.get(option.modelData.title)
                            font.pixelSize: Design.Theme.bodySize
                            color: Design.Theme.text
                        }
                    }
                }
            }
        }
        Design.DialogCheckBox {
            text: Design.UiText.get("显示项目导航")
            checked: !pane.host.hidden.includes("navigation")
            onToggled: {
                if (checked)
                    pane.host.showPanel("navigation");
                else
                    pane.host.hidePanel("navigation");
            }
        }
        Design.DialogCheckBox {
            text: Design.UiText.get("显示文件面板")
            checked: !pane.host.hidden.includes("files")
            onToggled: {
                if (checked)
                    pane.host.showPanel("files");
                else
                    pane.host.hidePanel("files");
            }
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            font.pixelSize: Design.Theme.captionSize
            color: Design.Theme.secondary
            text: Design.UiText.get("项目和团队页会暂时收起文件面板；工作区与聊天沿用布局偏好。")
        }
        Design.DialogAction {
            text: Design.UiText.get("调整分屏与面板位置")
            onClicked: {
                pane.host.arranging = true;
                pane.arrangingRequested();
            }
        }
        Design.DialogAction {
            text: Design.UiText.get("将当前布局设为全局默认")
            onClicked: pane.host.saveGlobalDefault()
        }
        Design.DialogAction {
            text: Design.UiText.get("移除当前覆盖，使用全局默认")
            onClicked: pane.host.inheritDefault()
        }
        Design.DialogAction {
            text: Design.UiText.get("恢复当前工作区内置布局")
            onClicked: pane.host.resetLayout()
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            visible: pane.host.recoveryNotice.length > 0
            text: pane.host.recoveryNotice
            color: Design.Theme.warning
            textFormat: Text.PlainText
        }
    }
}
