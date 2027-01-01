pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 主导航采用 Figma 的整行入口：36px 行高、20px 图标和 12px 图文间距。
AbstractButton {
    id: root
    property string iconName: ""
    property bool railStyle: false
    property bool compactCount: false
    property int badgeCount: 0
    property color badgeColor: railStyle ? Design.Theme.railText : Design.Theme.secondary
    property string shortcutLabel: ""
    property bool outlined: false
    implicitHeight: outlined ? 34 : 36
    implicitWidth: 192
    hoverEnabled: true
    activeFocusOnTab: true
    Accessible.name: text + (badgeCount > 0 ? " · " + badgeCount : "")
    readonly property bool primaryLink: ["team", "workflow", "link"].includes(iconName)
    leftPadding: outlined ? 10 : railStyle ? 8 : primaryLink ? 9 : 8
    rightPadding: outlined ? 10 : 8
    // 与行间空隙使用同一系统箭头，连续移动不切换手形。
    background: Rectangle {
        Design.HoverTint on color { id: tint; tracking: root.hovered && root.enabled }
        radius: root.railStyle ? 10 : root.outlined ? 6 : Design.Theme.controlRadius
        color: root.railStyle
             ? (root.checked || root.down ? Design.Theme.railSelected : tint.highlighted ? Design.Theme.railHover : Qt.alpha(Design.Theme.railHover, 0))
             : root.checked || root.down ? Design.Theme.selected : tint.highlighted ? Design.Theme.hover : root.outlined ? Qt.tint(Design.Theme.sidebar, Qt.alpha(Design.Theme.secondary, Design.Theme.dark ? 0.12 : 0.065)) : Qt.alpha(Design.Theme.hover, 0)
        Rectangle {
            width: 3; height: Math.min(16, parent.height / 2); radius: 1.5
            anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
            color: Design.Theme.accent
            visible: root.railStyle && root.checked
        }
        border.color: root.visualFocus ? (root.railStyle ? Design.Theme.railFocus : Design.Theme.accent) : "transparent"
    }
    contentItem: RowLayout {
        // 主侧栏使用固定图标槽，长短名称及未读徽标不会改变文字起点。
        spacing: root.outlined ? 10 : root.railStyle ? 12 : root.primaryLink ? 9 : 12
        Item {
            visible: !!root.iconName
            Layout.preferredWidth: root.outlined ? 16 : root.railStyle ? 20 : root.primaryLink ? 18 : 20
            Layout.preferredHeight: Layout.preferredWidth

            Design.Icon {
                anchors.fill: parent
                name: root.iconName
                navigation: true
                color: root.railStyle ? Design.Theme.navigationInk(name, root.checked || root.down)
                      : root.checked ? Design.Theme.accent : Qt.tint(Design.Theme.secondary, Qt.alpha(Design.Theme.text, 0.24))
            }
        }
        Text {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            // 通知直接在铃铛旁显示未读数，辅助功能仍朗读完整入口。
            textFormat: Text.PlainText
            text: root.compactCount && root.badgeCount > 0 ? String(root.badgeCount) : root.text
            elide: Text.ElideRight
            font.family: Design.Theme.font
            font.pixelSize: Design.Theme.bodySize
            font.weight: root.railStyle && root.checked ? Font.DemiBold : Font.Normal
            color: root.railStyle ? (root.checked || root.down ? Design.Theme.railSelectedText : Design.Theme.railText)
                  : root.compactCount && root.badgeCount > 0 ? root.badgeColor : root.checked ? Design.Theme.accent : root.outlined ? Design.Theme.secondary : Design.Theme.text
        }
        Text {
            visible: !root.compactCount && (!!root.shortcutLabel || root.badgeCount > 0)
            text: root.badgeCount > 0 ? root.badgeCount : root.shortcutLabel
            font.family: Design.Theme.font
            font.pixelSize: Design.Theme.captionSize
            // 未读数由入口指定语义色；快捷键提示仍使用次要文字色。
            color: root.railStyle && (root.checked || root.down) ? Design.Theme.railSelectedText : root.badgeCount > 0 ? root.badgeColor : root.railStyle ? Design.Theme.railSecondary : Design.Theme.secondary
        }
    }
}
