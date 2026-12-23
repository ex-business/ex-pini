pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 点击任务只切换本地选中项。原会话和成果通过独立入口再次核验权限。
ItemDelegate {
    id: tile
    required property var entry
    required property bool current
    property bool updated: false
    padding: 12
    Accessible.name: entry.caption + (updated ? " · " + Design.UiText.get("有更新") : "")
    ToolTip.visible: hovered && (title.truncated || status.truncated || nameLabel.truncated)
    ToolTip.text: entry.caption.replace(/&/g,"&amp;").replace(/</g,"&lt;")
    background: Rectangle {
        radius: 12
        color: tile.current ? Qt.tint(Design.Theme.background, Qt.alpha(Design.Theme.accent, 0.07)) :
            tile.hovered ? Design.Theme.hover : "transparent"
        Behavior on color {
            enabled: Design.Theme.motionEnabled && Design.InteractionMotion.allowed
            ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
        }
        border.color: tile.visualFocus ? Design.Theme.accent : tile.current ?
            Qt.alpha(Design.Theme.accent,0.27) : "transparent"
    }
    contentItem: RowLayout {
        spacing: 10
        Design.DefaultAvatar {
            Layout.preferredWidth: 31; Layout.preferredHeight: 31
            Layout.alignment: Qt.AlignTop
            identity: tile.entry.person || tile.entry.id
        }
        ColumnLayout {
            Layout.fillWidth: true; Layout.minimumWidth: 0
            spacing: 5
            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                Design.InterfaceLabel {
                    id: nameLabel
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    text: tile.entry.person || Design.UiText.get("员工任务")
                    textFormat: Text.PlainText; color: Design.Theme.text
                    elide: Text.ElideRight; font.pixelSize: 15; font.weight: Font.DemiBold
                }
                Design.InterfaceLabel {
                    visible: tile.updated && tile.availableWidth >= 236
                    text: Design.UiText.get("有更新")
                    font.pixelSize: 12; color: Design.Theme.accent
                }
                Rectangle { implicitWidth: 6; implicitHeight: 6; radius: 3; color: tile.entry.ink }
                Design.InterfaceLabel {
                    id: status
                    Layout.maximumWidth: Math.max(66, tile.availableWidth * 0.46)
                    text: tile.entry.label; color: tile.entry.ink
                    font.pixelSize: 13; font.weight: Font.Medium; elide: Text.ElideRight
                }
            }
            Design.InterfaceLabel {
                id: title
                Layout.fillWidth: true; Layout.minimumWidth: 0
                text: tile.entry.title; textFormat: Text.PlainText; color: Design.Theme.secondary
                font.pixelSize: 14; elide: Text.ElideRight
            }
        }
    }
}
