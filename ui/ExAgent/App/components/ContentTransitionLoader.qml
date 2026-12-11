pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 保留已创建页面；只在内容就绪时淡入，不动画布局尺寸或重建消息列表。
Loader {
    id: root
    asynchronous: true
    function reveal() {
        fade.stop()
        opacity = 1
        if (visible && status === Loader.Ready && Design.Theme.motionEnabled)
            fade.restart()
    }
    onVisibleChanged: reveal()
    onStatusChanged: reveal()
    Connections {
        target: Design.Theme
        function onMotionEnabledChanged() {
            if (!Design.Theme.motionEnabled) { fade.stop(); root.opacity = 1 }
        }
    }
    NumberAnimation {
        id: fade
        target: root
        property: "opacity"
        from: 0.72
        to: 1
        duration: Math.min(160, Design.Theme.disclosureDuration)
        easing.type: Easing.OutCubic
    }
}
