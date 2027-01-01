pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 拖动和连续切页需要立即命中最终位置，复用客户端已有的输入中断机制。
Behavior {
    property Design.MotionRegistration registration: Design.MotionRegistration { running: travel.running }
    property Connections interruption: Connections {
        target: Design.InteractionMotion
        function onInterrupted() { if (travel.running) travel.complete() }
    }
    NumberAnimation { id: travel; duration: 180; easing.type: Easing.OutCubic }
}
