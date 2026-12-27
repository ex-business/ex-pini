import QtQuick
import ExAgent.App as Design

// 图片、验收实拍共用短过渡；关闭时只淡出，不改变用户设置的查看倍率。
Transition {
    id: transition
    property bool closing: false
    readonly property int interval: Design.InteractionMotion.allowed
        ? (closing ? Design.Theme.pressDuration : Design.Theme.disclosureDuration) : 0
    ParallelAnimation {
        NumberAnimation {
            property: "opacity"
            from: transition.closing ? 1 : 0
            to: transition.closing ? 0 : 1
            duration: transition.interval
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            property: "scale"
            from: transition.closing ? 1 : 0.985
            to: 1
            duration: transition.interval
            easing.type: Easing.OutCubic
        }
    }
}
