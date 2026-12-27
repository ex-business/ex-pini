pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

// 页面与节点共用文字页签，保留32px点击区，用下划线表达当前页。
AbstractButton {
    id: root
    implicitWidth: Math.max(42, caption.implicitWidth + 12)
    implicitHeight: 32
    hoverEnabled: true
    Accessible.name: text
    contentItem: Text {
        id: caption
        text: root.text
        font.family: Design.Theme.font
        font.pixelSize: Design.Theme.bodySize
        color: root.checked || root.hovered ? Design.Theme.accent : Design.Theme.secondary
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
    }
    background: Item {
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            id: indicator
            width: parent.width
            height: 2
            color: Design.Theme.accent
            opacity: root.checked ? 1 : 0
            transform: Scale { origin.x: indicator.width / 2; xScale: 0.55 + 0.45 * indicator.opacity }
            Behavior on opacity {
                enabled: Design.Theme.motionEnabled && Design.InteractionMotion.allowed
                NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
            }
        }
        Rectangle { anchors.fill: parent; color: "transparent"; border.color: root.visualFocus ? Design.Theme.accent : "transparent"; radius: 4 }
    }
}
