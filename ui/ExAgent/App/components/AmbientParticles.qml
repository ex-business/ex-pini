pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 使用场景图绘制少量圆点。暂停时保留当前位置，不加载网页或逐帧创建对象。
Item {
    id: scene
    required property bool snow
    required property bool playing
    property real phase
    NumberAnimation on phase {
        from: 0; to: 1; duration: 60000
        loops: Animation.Infinite
        paused: !scene.playing
    }
    Repeater {
        model: scene.snow ? 76 : 40
        delegate: Rectangle {
            required property int index
            // 固定种子避免切换窗口重新随机排布。整数周期使循环首尾衔接。
            readonly property real seed: ((index * 71 + 13) % 109) / 109
            readonly property real t: (scene.phase * (2 + index % 4) + seed) % 1
            readonly property real angle: 6.283185 * (seed + scene.phase * (3 + index % 5))
            width: (scene.snow ? 2 : 3) + index % 4
            height: width
            radius: width / 2
            x: ((index * 47 + 3) % 83) / 83 * scene.width + Math.sin(angle) * (scene.snow ? 14 : 28)
            y: (scene.snow ? t : 1 - t) * (scene.height + 16) - 8
            color: scene.snow ? (Design.Theme.dark ? "#eef7ff" : "#6994c9") : Design.Theme.accent
            opacity: Math.min(1, t * 12, (1 - t) * 12) * (scene.snow ? .42 + seed * .54 : .55 + .4 * Math.sin(angle))
            Rectangle {
                visible: !scene.snow
                anchors.centerIn: parent
                width: parent.width * 3
                height: width
                radius: width / 2
                color: parent.color
                opacity: .14
            }
        }
    }
}
