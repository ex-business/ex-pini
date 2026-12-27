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
    // 同一个阅读区切换会话也需要入场，流式正文和草稿变化不改变身份。
    property string contentKey: ""
    property real offset: 0
    // 连续阅读只改变明度，整列文字与鼠标命中位置保持不动。
    property bool stationary: false
    // 侧栏首次入场从透明开始，同一栏内换文档只轻微淡入，避免白屏。
    property bool reader: false
    property bool entering: false
    readonly property real distance: reader && entering ? 12 : horizontal ? 6 : 4
    readonly property real contentOpacity: 1 - (reader && entering ? 1 : 0.22) * offset / distance
    x: horizontal && (!reader || entering) ? offset : 0
    y: horizontal || stationary ? 0 : offset
    // 只移动渲染坐标。保留完整首帧和点击区域，不在切换时重排或清空页面。
    property NumberAnimation enter: NumberAnimation {
        target: motion
        property: "offset"
        from: motion.distance
        to: 0
        duration: Math.round(Design.Theme.disclosureDuration * (motion.reader && motion.entering ? 1.3 : 1))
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
    // 同一帧内的挂载、就绪和身份变化合并，隐藏后不再播放过期内容。
    function present(opening) {
        if (!shown) return
        const now = Date.now()
        if (enter.running && now - lastShown < 16) return
        const rapid = now - lastShown < 240
        lastShown = now
        finish()
        entering = reader && opening
        if (!rapid && Design.Theme.motionEnabled && Design.InteractionMotion.allowed)
            enter.start()
    }
    onShownChanged: {
        if (shown) present(true)
        else finish()
    }
    onContentKeyChanged: if (shown) present(false)
}
