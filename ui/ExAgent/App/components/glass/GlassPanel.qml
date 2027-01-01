pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import ExAgent.App as Design

Item {
    id: glass
    required property var sky
    property int rounding: 22
    property real minimumCoverage: .52
    readonly property bool flat: Design.WorkbenchPreferences.solidPanels
    readonly property real coverage: flat ? 1 : Math.max(minimumCoverage, Math.min(.96, Design.WorkbenchPreferences.glassFill / 100))
    readonly property color ink: Design.Theme.dark ? Design.Theme.surface : "#ffffff"
    // 始终相对桌布取样，跟随承载层移动、滚动和卡片换位。窗口间不共享纹理。
    function offset() {
        let parentItem = glass
        let x = 0, y = 0
        while (parentItem && parentItem !== sky?.parent) {
            x += parentItem.x
            y += parentItem.y
            parentItem = parentItem.parent
        }
        return Qt.rect(x - (sky?.x || 0),y - (sky?.y || 0), Math.max(1,width), Math.max(1,height))
    }
    Loader {
        anchors.fill: parent
        active: glass.visible && !!glass.sky?.frosted && width > 0 && height > 0
        sourceComponent: Item {
            ShaderEffectSource {
                id: slice
                anchors.fill: parent
                sourceItem: glass.sky.texture
                sourceRect: glass.offset()
                visible: false
                smooth: true
            }
            Rectangle {
                id: mask
                anchors.fill: parent
                layer.enabled: true
                visible: false
                radius: glass.rounding
            }
            MultiEffect {
                anchors.fill: parent
                source: slice
                maskEnabled: true
                maskSource: mask
            }
        }
    }
    Rectangle {
        anchors.fill: parent
        radius: glass.rounding
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.alpha(glass.ink, Math.min(1,glass.coverage+.1)) }
            GradientStop { position: 1; color: Qt.alpha(glass.ink, glass.coverage) }
        }
        border.color: glass.flat ? Design.Theme.border : Design.Theme.dark ? "#38ffffff" : "#c7ffffff"
    }
}
