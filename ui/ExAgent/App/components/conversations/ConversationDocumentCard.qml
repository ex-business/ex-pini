pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 消息中的文档入口统一尺寸、焦点和截断提示。
AbstractButton {
    id: card
    property string iconName: "file"
    property string subtitle: ""
    implicitHeight: 56
    implicitWidth: 160
    horizontalPadding: 16
    hoverEnabled: true
    activeFocusOnTab: true
    Accessible.name: text + " · " + subtitle
    background: Rectangle {
        Design.HoverTint on color {}
        radius: Design.Theme.messageRadius
        color: card.down ? Design.Theme.selected : card.hovered ? Design.Theme.hover : Design.Theme.sidebar
        border.color: card.visualFocus ? Design.Theme.accent : "transparent"
    }
    contentItem: RowLayout {
        spacing: 12
        Design.Icon { name: card.iconName; implicitWidth: 18; implicitHeight: 18 }
        ColumnLayout {
            spacing: 4
            Layout.fillWidth: true
            Design.InterfaceLabel {
                Layout.fillWidth: true
                text: card.text
                textFormat: Text.PlainText
                color: Design.Theme.text
                font.pixelSize: 13
                font.weight: Font.Medium
                elide: Text.ElideRight
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true
                text: card.subtitle
                textFormat: Text.PlainText
                color: Design.Theme.secondary
                font.pixelSize: 12
                elide: Text.ElideRight
            }
        }
        Design.Icon { name: "right"; implicitWidth: 14; implicitHeight: 14 }
    }
    ToolTip.visible: hovered && (contentItem.width < 300 || text.length > 28)
    ToolTip.text: Accessible.name
    ToolTip.delay: 500
}
