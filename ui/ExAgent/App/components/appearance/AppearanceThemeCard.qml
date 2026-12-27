pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

// 用轻量图形模拟会话比例，避免在主题列表重复创建真实会话和编辑器。
AbstractButton {
    id: card
    required property var themeData
    property bool selected: false
    property bool applied: false
    readonly property var colors: themeData.colors
    readonly property string title: themeData.id === "light" ? "Pini Blue" : Design.UiText.get(themeData.name)
    implicitWidth: 244
    implicitHeight: 136
    padding: 0
    hoverEnabled: true
    Accessible.name: title
    Accessible.checkable: true
    Accessible.checked: selected
    background: Item {}
    contentItem: Item {
        Item {
            width: parent.width
            height: 104
            Rectangle { anchors.fill: parent; radius: 7; color: card.colors.background }
            Rectangle {
                x: 1; y: 1; width: Math.round(parent.width * .23); height: 102
                radius: 6; color: card.colors.sidebar
                Rectangle { x: 5; y: 29; width: parent.width - 10; height: 12; color: card.colors.selected; radius: 2 }
                Repeater {
                    model: 4
                    Rectangle {
                        required property int index
                        x: 10; y: 17 + index * 16; height: 4
                        width: Math.min(parent.width - 16, 22 + index % 2 * 9)
                        color: index === 1 ? card.colors.accent : card.colors.secondary
                        opacity: index === 1 ? 1 : .45; radius: 2
                    }
                }
            }
            Item {
                x: Math.round(parent.width * .23) + 16
                width: Math.max(42, parent.width - x - 16)
                Repeater {
                    model: 2
                    Item {
                        required property int index
                        y: 16 + index * 27; width: parent.width
                        Rectangle { width: 10; height: 10; radius: 5; color: parent.index ? card.colors.accent : card.colors.selected }
                        Rectangle { x: 17; y: 1; width: Math.min(34,parent.width-17); height: 4; color: card.colors.text; radius: 2 }
                        Rectangle { x: 17; y: 10; width: (parent.width-17) * (parent.index ? .62 : .83); height: 4; color: card.colors.secondary; opacity: .5; radius: 2 }
                    }
                }
                Rectangle {
                    y: 73; height: 19; width: parent.width; radius: 4
                    color: card.colors.background; border.color: card.colors.border
                    Rectangle { x: parent.width-16; y: 4; width: 11; height: 11; radius: 3; color: card.colors.accent }
                }
            }
            Rectangle {
                anchors.fill: parent; radius: 7; color: "transparent"
                border.width: card.selected || card.visualFocus ? 2 : 1
                border.color: card.selected || card.hovered || card.visualFocus ? Design.Theme.accent : Design.Theme.border
            }
        }
        Design.InterfaceLabel {
            y: 112; width: parent.width - badge.width - 6
            text: card.title; textFormat: Text.PlainText; elide: Text.ElideRight
            color: card.selected ? Design.Theme.accent : Design.Theme.text
        }
        Design.InterfaceLabel {
            id: badge
            y: 112; anchors.right: parent.right
            text: card.applied ? Design.UiText.get("已应用") : ""
            font.pixelSize: Design.Theme.captionSize; color: Design.Theme.accent
        }
    }
}
