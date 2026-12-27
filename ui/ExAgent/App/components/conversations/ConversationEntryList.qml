pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 仅显示宿主筛选后的任职，点击只打开会话，不发消息或应用配置。
ColumnLayout {
    id: root
    required property var contexts
    required property string title
    required property string description
    signal chosen(string binding)
    spacing: 12

    Design.InterfaceLabel {
        Layout.fillWidth: true
        visible: !!root.title
        text: root.title
        font.pixelSize: Design.Theme.pageTitleSize
        font.weight: Font.Medium
        color: Design.Theme.text
        wrapMode: Text.Wrap
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        text: root.description
        font.pixelSize: Design.Theme.bodySize
        color: Design.Theme.secondary
        wrapMode: Text.Wrap
    }
    ListView {
        id: choices
        Layout.fillWidth: true
        Layout.minimumHeight: 0
        Layout.fillHeight: true
        Layout.topMargin: 8
        clip: true
        model: root.contexts
        spacing: 4
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar {}
        delegate: ItemDelegate {
            id: entry
            required property var modelData
            readonly property string actionLabel: Design.UiText.get(modelData.session ? "继续会话" : "开始会话")
            width: choices.width - 12
            height: 64
            activeFocusOnTab: true
            leftPadding: 12
            rightPadding: 12
            Accessible.name: actionLabel + " · " + modelData.label
            Accessible.onPressAction: root.chosen(modelData.binding)
            onClicked: root.chosen(modelData.binding)
            background: Rectangle {
                radius: Design.Theme.controlRadius
                color: entry.hovered || entry.visualFocus ? Design.Theme.hover : "transparent"
                border.color: entry.visualFocus ? Design.Theme.accent : "transparent"
            }
            contentItem: RowLayout {
                spacing: 12
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 4
                    Design.EmployeeIdentity {
                        Layout.fillWidth: true
                        name: entry.modelData.employeeName || entry.modelData.label
                    }
                    Design.InterfaceLabel {
                        Layout.fillWidth: true
                        Layout.leftMargin: 32
                        text: {
                            const label = entry.modelData.label
                            const suffix = " · " + entry.modelData.employeeName
                            return label.endsWith(suffix) ? label.slice(0, -suffix.length) : label
                        }
                        textFormat: Text.PlainText
                        elide: Text.ElideMiddle
                        color: Design.Theme.secondary
                        font.pixelSize: Design.Theme.captionSize
                    }
                }
                Design.InterfaceLabel {
                    visible: entry.width >= 380
                    text: entry.actionLabel
                    font.pixelSize: Design.Theme.captionSize
                    color: entry.hovered ? Design.Theme.accent : Design.Theme.secondary
                }
                Design.Icon { name: "right"; implicitWidth: 16; implicitHeight: 16; color: Design.Theme.secondary }
            }
            ToolTip.visible: hovered
            ToolTip.delay: 650
            ToolTip.text: modelData.label
        }
    }
}
