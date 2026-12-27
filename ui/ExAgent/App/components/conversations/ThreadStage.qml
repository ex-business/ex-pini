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
    // 序号表示本批列表顺序，用来区分同名任务。特殊状态与更新提示保留完整的两行布局。
    property int sequence: 0
    readonly property bool verified: entry.label === Design.UiText.get("验收通过")
    readonly property bool compact: sequence > 0 && !updated && width >= 240 &&
        entry.state === 4 && (entry.label === Design.UiText.get("已完成") || verified)
    padding: compact ? 8 : 12
    Accessible.name: (compact ? sequence + " · " : "") + entry.caption + (updated ? " · " + Design.UiText.get("有更新") : "")
    Accessible.role: Accessible.Button
    Accessible.selected: current
    hoverEnabled: true
    // 只有被截断的内容才需要补充提示，避免移入每一行都遮住相邻任务。
    ToolTip.delay: 600
    ToolTip.visible: hovered && !down && (compact ? compactTitle.truncated || compactPerson.truncated :
        title.truncated || status.truncated || nameLabel.truncated)
    ToolTip.text: entry.caption.replace(/&/g,"&amp;").replace(/</g,"&lt;")
    background: Rectangle {
        radius: 8
        // 悬停与选中共用固定强调色。焦点描边独立显示，键盘用户始终可定位当前行。
        color: "transparent"
        border.color: tile.visualFocus ? Design.Theme.accent : "transparent"
        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            color: Qt.alpha(Design.Theme.accent, 0.08)
            border.color: tile.current ? Qt.alpha(Design.Theme.accent, 0.27) : "transparent"
            opacity: tile.down || tile.current ? 1 : tile.hovered ? 0.45 : 0
            Behavior on opacity {
                enabled: Design.Theme.motionEnabled && Design.InteractionMotion.allowed
                NumberAnimation { duration: Design.Theme.pressDuration; easing.type: Easing.OutQuad }
            }
        }
    }
    contentItem: RowLayout {
        spacing: 8
        Design.InterfaceLabel {
            visible: tile.compact
            text: String(tile.sequence).padStart(2,"0")
            font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
        }
        Design.InterfaceLabel {
            id: compactTitle
            visible: tile.compact
            Layout.fillWidth: true; Layout.minimumWidth: 0
            text: tile.entry.title; textFormat: Text.PlainText; color: Design.Theme.text
            font.pixelSize: Design.Theme.bodySize; elide: Text.ElideRight
        }
        Design.InterfaceLabel {
            visible: tile.compact && tile.verified
            text: tile.entry.label
            font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
        }
        Design.DefaultAvatar {
            Layout.preferredWidth: tile.compact ? 22 : 30
            Layout.preferredHeight: Layout.preferredWidth
            Layout.alignment: tile.compact ? Qt.AlignVCenter : Qt.AlignTop
            identity: tile.entry.person || tile.entry.id
        }
        Design.InterfaceLabel {
            id: compactPerson
            visible: tile.compact
            Layout.preferredWidth: 42
            text: tile.entry.person || Design.UiText.get("员工任务")
            textFormat: Text.PlainText; color: Design.Theme.secondary
            font.pixelSize: Design.Theme.bodySize; elide: Text.ElideRight
        }

        ColumnLayout {
            visible: !tile.compact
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
                    elide: Text.ElideRight; font.pixelSize: Design.Theme.bodySize; font.weight: Font.DemiBold
                }
                Design.InterfaceLabel {
                    visible: tile.updated && tile.availableWidth >= 236
                    text: Design.UiText.get("有更新")
                    font.pixelSize: Design.Theme.captionSize; color: Design.Theme.accent
                }
                Rectangle { implicitWidth: 6; implicitHeight: 6; radius: 3; color: tile.entry.ink }
                Design.InterfaceLabel {
                    id: status
                    Layout.maximumWidth: Math.max(66, tile.availableWidth * 0.46)
                    text: tile.entry.label; color: tile.entry.ink
                    font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium; elide: Text.ElideRight
                }
            }
            Design.InterfaceLabel {
                id: title
                Layout.fillWidth: true; Layout.minimumWidth: 0
                text: tile.entry.title; textFormat: Text.PlainText; color: Design.Theme.secondary
                font.pixelSize: Design.Theme.bodySize; elide: Text.ElideRight
            }
        }
    }
}
