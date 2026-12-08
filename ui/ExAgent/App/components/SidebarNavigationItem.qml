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
    property int badgeCount: 0
    property color badgeColor: Design.Theme.secondary
    property string shortcutLabel: ""
    property bool outlined: false
    implicitHeight: 36
    implicitWidth: 192
    hoverEnabled: true
    activeFocusOnTab: true
    Accessible.name: text
    leftPadding: 8
    rightPadding: 8
    transform: Design.PressFeedback {
        button: root
    }
    HoverHandler {
        cursorShape: Qt.PointingHandCursor
    }
    background: Rectangle {
        radius: Design.Theme.controlRadius
        color: root.checked ? Design.Theme.selected : root.hovered ? Design.Theme.hover : root.outlined ? Design.Theme.background : "transparent"
        border.color: root.visualFocus ? Design.Theme.accent : root.outlined ? Design.Theme.border : "transparent"
    }
    contentItem: RowLayout {
        spacing: root.outlined ? 8 : 12
        Item {
            visible: !!root.iconName || root.hasAsset
            Layout.preferredWidth: root.outlined ? 16 : 20
            Layout.preferredHeight: Layout.preferredWidth

            Design.Icon {
                anchors.fill: parent
                name: root.iconName
                color: root.checked && !root.hasAsset ? Design.Theme.accent : Design.Theme.secondary
            }
        }
        Text {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: root.text
            elide: Text.ElideRight
            font.family: Design.Theme.font
            font.pixelSize: 13
            color: root.checked ? Design.Theme.accent : root.outlined ? Design.Theme.secondary : Design.Theme.text
        }
        Text {
            visible: !!root.shortcutLabel || root.badgeCount > 0
            text: root.badgeCount > 0 ? root.badgeCount : root.shortcutLabel
            font.family: Design.Theme.font
            font.pixelSize: 12
            // 未读数由入口指定语义色；快捷键提示仍使用次要文字色。
            color: root.badgeCount > 0 ? root.badgeColor : Design.Theme.secondary
        }
    }
}
