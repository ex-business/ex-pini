pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 仅移入时柔和显色。移出、选中及按下立即落位，快速扫过多行时不留下亮带。
Behavior {
    id: tint
    // 左侧导航仅在指针停留后点亮。快速掠过只取消计时，不排队播放。
    property bool tracking: false
    property bool settled: false
    readonly property bool highlighted: tracking && (settled || !Design.Theme.motionEnabled)
    property Timer dwell: Timer {
        interval: 60
        onTriggered: tint.settled = tint.tracking
    }
    onTrackingChanged: {
        settled = false
        if (tracking) dwell.restart()
        else dwell.stop()
    }
    enabled: Design.Theme.motionEnabled && Design.InteractionMotion.allowed
             && targetValue !== undefined && (Qt.colorEqual(targetValue, Design.Theme.hover) || Qt.colorEqual(targetValue, Design.Theme.railHover))
    ColorAnimation { duration: 80; easing.type: Easing.OutQuad }
}
