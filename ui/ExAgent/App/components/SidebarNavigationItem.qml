pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 主导航采用 Figma 的整行入口：36px 行高、20px 图标和 12px 图文间距。
AbstractButton {
    id: root
    property string iconName: ""
    property url assetSource: ""
    readonly property bool hasAsset: String(assetSource).length > 0
    property bool compactCount: false
    property int badgeCount: 0
    property color badgeColor: Design.Theme.secondary
    property string shortcutLabel: ""
    property bool outlined: false
    implicitHeight: outlined ? 34 : 36
    implicitWidth: 192
    hoverEnabled: true
    activeFocusOnTab: true
    Accessible.name: text + (badgeCount > 0 ? " · " + badgeCount : "")
    readonly property bool primaryLink: ["team", "branch", "link"].includes(iconName)
    leftPadding: outlined ? 10 : primaryLink ? 9 : 8
    rightPadding: outlined ? 10 : 8
    // 整行导航立即反馈按下状态，文字与图标保持在同一像素位置。
    HoverHandler {
        cursorShape: Qt.PointingHandCursor
    }
    background: Rectangle {
        radius: root.outlined ? 6 : Design.Theme.controlRadius
        color: root.checked || root.down ? Design.Theme.selected : root.hovered ? Design.Theme.hover : root.outlined ? Qt.tint(Design.Theme.sidebar, Qt.alpha(Design.Theme.secondary, Design.Theme.dark ? 0.12 : 0.065)) : "transparent"
        border.color: root.visualFocus ? Design.Theme.accent : "transparent"
    }
    contentItem: RowLayout {
        spacing: root.outlined ? 10 : root.primaryLink ? 9 : 12
        Item {
            visible: !!root.iconName || root.hasAsset
            Layout.preferredWidth: root.outlined ? 16 : root.primaryLink ? 18 : 20
            Layout.preferredHeight: Layout.preferredWidth

            Design.Icon {
                anchors.fill: parent
                name: root.iconName
                color: root.checked ? Design.Theme.accent : Design.Theme.secondary
            }
        }
        Text {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            // 通知直接在铃铛旁显示未读数，辅助功能仍朗读完整入口。
            text: root.compactCount && root.badgeCount > 0 ? String(root.badgeCount) : root.text
            elide: Text.ElideRight
            font.family: Design.Theme.font
            font.pixelSize: 13
            color: root.compactCount && root.badgeCount > 0 ? root.badgeColor : root.checked ? Design.Theme.accent : root.outlined ? Design.Theme.secondary : Design.Theme.text
        }
        Text {
            visible: !root.compactCount && (!!root.shortcutLabel || root.badgeCount > 0)
            text: root.badgeCount > 0 ? root.badgeCount : root.shortcutLabel
            font.family: Design.Theme.font
            font.pixelSize: 12
            // 未读数由入口指定语义色；快捷键提示仍使用次要文字色。
            color: root.badgeCount > 0 ? root.badgeColor : Design.Theme.secondary
        }
    }
}
