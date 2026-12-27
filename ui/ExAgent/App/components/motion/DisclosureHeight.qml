pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 仅用户改变展开状态时启用；列表复用、异步内容增长和滚动布局不做高度补间。
Behavior {
    property bool allowed: true
    // 手动模式只消费点击引起的第一次高度变化，不追逐后续异步排版、流式输出或权限刷新。
    // 指令只在从零高度首次展开时播放，后续宽度变化不再触发。
    // 仅固定宽度、手动切换的文档允许裁剪长内容。
    property bool longDocument: false
    property bool shortChange: false
    property bool revealOnly: false
    property real lastHeight: 0
    property bool opening: false
    property bool manual: false
    property double armedAt: 0
    property bool requested: false
    function arm() {
        armedAt = Date.now()
    }
    property bool ready: false
    property double previousChangeMs: 0
    property bool rapidChange: false
    // 连续反向时立即采用最新高度，不能继续逐帧排版或排队播放上一段收起。
    onTargetValueChanged: {
        // 大段输出一次采用实测高度，避免全屏消息在每帧重排。
        shortChange = Math.abs(targetValue - lastHeight) <= 240
        opening = lastHeight === 0 && targetValue > 0
        lastHeight = targetValue
        const now = Date.now()
        requested = manual && armedAt > 0 && now - armedAt < 100
        armedAt = 0
        if (manual && !requested) return
        rapidChange = previousChangeMs > 0 && now - previousChangeMs < Design.Theme.disclosureDuration + 40
        previousChangeMs = now
    }
    enabled: ready && (shortChange || (manual && longDocument)) && allowed && (!revealOnly || opening) && (!manual || requested) && !rapidChange && Design.Theme.motionEnabled && Design.InteractionMotion.allowed
    onEnabledChanged: if (!enabled && heightMotion && heightMotion.running) heightMotion.complete()
    Component.onCompleted: ready = true
    readonly property bool running: heightMotion.running
    property Design.MotionRegistration registration: Design.MotionRegistration { running: heightMotion.running }
    property Connections interruption: Connections {
        target: Design.InteractionMotion
        function onInterrupted() { if (heightMotion.running) heightMotion.complete() }
    }
    NumberAnimation { id: heightMotion; duration: Design.Theme.disclosureDuration; easing.type: Easing.OutCubic }
}
