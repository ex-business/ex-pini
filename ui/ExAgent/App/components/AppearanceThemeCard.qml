pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

// 主题卡只渲染色块；96px 预览与独立说明行沿用 Figma 标准，不创建业务视图。
AbstractButton {
    id: card
    required property var themeData
    property bool selected: false
    readonly property var colors: themeData.colors
    implicitWidth: 244
    implicitHeight: 136
    hoverEnabled: true
    Accessible.name: Design.UiText.get(themeData.name)
    Accessible.checkable: true
    Accessible.checked: selected
    background: Item {}
    contentItem: Column {
        spacing: 8
        Rectangle {
            width: card.availableWidth
            height: 96
            radius: Design.Theme.controlRadius
            color: card.colors.background
            border.width: card.selected || card.visualFocus ? 2 : 1
            border.color: card.selected || card.visualFocus ? Design.Theme.accent : Design.Theme.border
            Rectangle {
                x: 8; y: 8; width: 46; height: 76; color: card.colors.sidebar
                Column {
                    x: 4; y: 4; spacing: 8
                    Rectangle { width: 34; height: 12; radius: 2; color: card.colors.selected }
                    Repeater { model: 3; Rectangle { width: 34; height: 4; radius: 2; color: card.colors.border } }
                }
            }
            Column {
                x: 66; y: 12; width: Math.max(0, parent.width - 82); spacing: 8
                Rectangle { width: Math.min(72, parent.width); height: 7; radius: 2; color: card.colors.secondary }
                Repeater { model: 3; Rectangle { width: parent.width; height: 4; radius: 2; color: card.colors.border } }
            }
        }
        Text {
            width: card.availableWidth
            text: (card.selected ? Design.UiText.get("已选") + " · " : "") + Design.UiText.get(card.themeData.name)
            textFormat: Text.PlainText
            color: card.selected ? Design.Theme.accent : Design.Theme.secondary
            font.pixelSize: 12
            elide: Text.ElideRight
        }
    }
}
