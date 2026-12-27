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
    property bool featured: false
    readonly property bool cover: enabled && featured && width >= 410
    implicitHeight: cover ? Math.min(178, Math.max(132, width * 0.26)) : 64
    implicitWidth: 160
    horizontalPadding: cover ? 24 : 16
    hoverEnabled: true
    activeFocusOnTab: true
    Accessible.name: text + " · " + subtitle
    background: Rectangle {
        Design.HoverTint on color {}
        gradient: card.cover ? coverGradient : null
        Gradient {
            id: coverGradient
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: card.down ? Qt.darker(Design.Theme.coverBase, 1.12) : Design.Theme.coverBase }
            GradientStop { position: 1; color: card.hovered ? Design.Theme.accent : Design.Theme.coverEdge }
        }
        Loader {
            active: card.cover
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(400, parent.width * 0.59)
            height: parent.height
            sourceComponent: Design.BrandRibbon { onCover: true }
        }
        radius: Design.Theme.messageRadius
        color: card.down ? Design.Theme.selected : card.hovered ? Design.Theme.hover : Design.Theme.sidebar
        border.width: card.visualFocus ? 2 : 1
        border.color: card.visualFocus ? (card.cover ? Design.Theme.railFocus : Design.Theme.accent)
                    : card.cover ? "transparent" : Design.Theme.divider
    }
    contentItem: RowLayout {
        spacing: 12
        Design.Icon { visible: !card.cover; name: card.iconName; color: Design.Theme.accent; implicitWidth: 20; implicitHeight: 20 }
        ColumnLayout {
            spacing: card.cover ? 10 : 4
            Layout.minimumWidth: 0
            Layout.fillWidth: true
            Design.InterfaceLabel {
                Layout.fillWidth: true
                text: card.text
                textFormat: Text.PlainText
                color: !card.enabled ? Design.Theme.secondary : card.cover ? Design.Theme.coverInk : Design.Theme.text
                font.pixelSize: card.cover ? Design.Theme.pageTitleSize : Design.Theme.bodySize
                font.weight: card.cover ? Font.DemiBold : Font.Medium
                elide: Text.ElideRight
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true
                text: card.subtitle
                textFormat: Text.PlainText
                color: card.cover ? Design.Theme.coverInk : Design.Theme.secondary
                font.pixelSize: card.cover ? Design.Theme.bodySize : Design.Theme.captionSize
                elide: Text.ElideRight
            }
            Rectangle {
                visible: card.cover
                radius: 8
                implicitWidth: readLabel.implicitWidth + 26
                implicitHeight: 30
                color: Design.Theme.coverInk
                Design.InterfaceLabel {
                    id: readLabel
                    anchors.centerIn: parent
                    text: Design.UiText.get("阅读") + "  →"
                    font.weight: Font.DemiBold
                    font.pixelSize: Design.Theme.bodySize
                    color: Design.Theme.coverBase
                }
            }
        }
        Item { visible: card.cover; Layout.preferredWidth: Math.min(314, card.width * 0.4) }
        Design.Icon { visible: card.enabled && !card.cover; name: "right"; implicitWidth: 14; implicitHeight: 14 }
    }
    ToolTip.visible: hovered && (contentItem.width < 300 || text.length > 28)
    ToolTip.text: Accessible.name
    ToolTip.delay: 500
}
