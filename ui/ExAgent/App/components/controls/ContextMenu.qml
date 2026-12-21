pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import ExAgent.App as Design

// 所有菜单复用一套尺寸、避边和键盘策略；操作语义由调用方提供。
Menu {
    id: menu
    popupType: Popup.Item
    padding: 6
    margins: 10
    overlap: 0
    implicitWidth: 252
    font.pixelSize: Design.Theme.bodySize
    font.family: Design.Theme.font
    background: Rectangle {
        radius: Design.Theme.metrics.menuRadius
        color: Design.Theme.tokens.menuSurface
        border.color: Design.Theme.tokens.menuBorder
        RectangularShadow { anchors.fill: parent; z: -1; radius: Design.Theme.metrics.menuRadius; blur: 24; offset: Qt.vector2d(0, 6); color: Design.Theme.tokens.shadow }
    }
    enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Design.Theme.pressDuration } }
    exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: Design.Theme.pressDuration } }
    delegate: Design.ContextMenuItem { }
}
