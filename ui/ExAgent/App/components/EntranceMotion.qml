pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

Translate {
    id: motion
    required property Item targetItem
    property bool horizontal: false
    property bool ready: true
    property bool mounted: false
    readonly property bool shown: mounted && ready && targetItem && targetItem.visible
    property real offset: 0
    x: horizontal ? offset : 0
    y: horizontal ? 0 : offset
    // 只移动渲染坐标。保留完整首帧和点击区域，不在切换时重排或清空页面。
    property NumberAnimation enter: NumberAnimation {
        target: motion
        property: "offset"
        from: motion.horizontal ? 8 : 4
        to: 0
        duration: motion.horizontal ? 160 : 140
        easing.type: Easing.OutCubic
    }
    property Design.MotionRegistration registration: Design.MotionRegistration {
        running: motion.enter.running
    }
    function finish() {
        enter.stop()
        offset = 0
    }
    property Connections input: Connections {
        target: Design.InteractionMotion
        function onInterrupted() { motion.finish() }
    }
    property Connections theme: Connections {
        target: Design.Theme
        function onMotionEnabledChanged() { if (!Design.Theme.motionEnabled) motion.finish() }
    }
    // 快速往返时直接呈现最新内容，不重放尚未结束的入场。
    property double lastShown: 0
    Component.onCompleted: mounted = true
    Component.onDestruction: finish()
    onShownChanged: {
        finish()
        if (!shown) return
        const now = Date.now()
        const rapid = now - lastShown < 240
        lastShown = now
        if (!rapid && Design.Theme.motionEnabled && Design.InteractionMotion.allowed)
            enter.start()
    }
}
