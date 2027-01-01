pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import ExAgent.App as Design

Item {
    id: sky
    // 只采样应用自带的桌布。所有卡片共享模糊纹理，不采集会话正文和屏幕。
    readonly property bool frosted: visible && !Design.WorkbenchPreferences.solidPanels &&
        Design.WorkbenchPreferences.glassBlur > 0 && GraphicsInfo.api !== GraphicsInfo.Software
    readonly property alias texture: softened
    Rectangle { anchors.fill: parent; color: Design.Theme.background }
    Item {
        id: art
        anchors.fill: parent
        visible: !Design.WorkbenchPreferences.solidPanels
        layer.enabled: sky.frosted
        Image {
            anchors.fill: parent
            source: Qt.resolvedUrl("../assets/glass-waves.svg")
            sourceSize: Qt.size(1800,1128)
            fillMode: Image.Stretch
            asynchronous: true
        }
        Rectangle {
            anchors.fill: parent
            color: Design.Theme.dark ? "#c8162445" : "#0fffffff"
        }
    }
    MultiEffect {
        id: softened
        anchors.fill: parent
        source: art
        visible: false
        layer.enabled: sky.frosted
        autoPaddingEnabled: false
        blurEnabled: sky.frosted
        blurMax: 48
        blur: Math.max(0,Math.min(1,Design.WorkbenchPreferences.glassBlur/48))
        saturation: 0.32
    }
}
