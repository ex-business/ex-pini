pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 使用场景图绘制少量圆点。暂停时保留当前位置，不加载网页或逐帧创建对象。
Item {
    id: scene
    required property bool snow
    required property bool playing
    required property int density
    required property int speed
    required property int diameter
    required property point cursor
    required property bool interactive
    property real phase
    property point origin
    property real spread: 1
    property real rotationSeed
    // 复用八个光点。随机方向和落距仅在触发时生成，快速连点不叠加动画。
    function scatter(p) {
        if (!interactive || burst.running) return
        origin = p
        rotationSeed = Math.random() * 6.28
        burst.start()
    }
    // 空闲时只点亮边缘，避免在正文上模拟点击反馈。
    Timer {
        id: sparkle
        interval: 6500
        running: scene.interactive
        repeat: true
        onTriggered: {
            interval = 6000 + Math.floor(Math.random() * 6500)
            scene.scatter(Qt.point(scene.width * (Math.random() < .5 ? .08 : .92),
                                   scene.height * (.18 + .64 * Math.random())))
        }
    }
    onInteractiveChanged: if (!interactive) { burst.stop(); spread = 1 }
    NumberAnimation {
        id: burst
        target: scene; property: "spread"
        from: 0; to: 1; duration: 1050
        easing.type: Easing.OutQuad
    }
    Repeater {
        model: scene.interactive ? 8 : 0
        delegate: Rectangle {
            required property int index
            readonly property real angle: scene.rotationSeed + index * 0.7854
            readonly property real distance: (28 + 36 * Math.abs(Math.sin(angle * 7.7))) * scene.spread
            width: Math.max(3,scene.diameter * .85)
            height: width
            radius: width / 2
            color: scene.snow && Design.Theme.dark ? "#eef7ff" : Design.Theme.accent
            opacity: 1 - scene.spread * scene.spread
            x: scene.origin.x + Math.cos(angle) * distance - radius
            y: scene.origin.y + Math.sin(angle) * distance - radius + (scene.snow ? 25 : -14) * scene.spread
        }
    }
    NumberAnimation on phase {
        from: 0; to: 1; duration: Math.round(6000000 / scene.speed)
        loops: Animation.Infinite
        paused: !scene.playing
    }
    // 只平滑一次指针轨迹，避免为每一颗粒子同时启动两个补间动画。
    property real pointerX: cursor.x
    property real pointerY: cursor.y
    Behavior on pointerX { enabled: scene.interactive; SmoothedAnimation { duration: 115; velocity: -1 } }
    Behavior on pointerY { enabled: scene.interactive; SmoothedAnimation { duration: 115; velocity: -1 } }
    Repeater {
        model: scene.density
        delegate: Rectangle {
            required property int index
            // 固定种子避免切换窗口重新随机排布。整数周期使循环首尾衔接。
            readonly property real seed: ((index * 71 + 13) % 149) / 149
            readonly property real t: (scene.phase * (2 + index % 4) + seed) % 1
            readonly property real angle: 6.283185 * (seed + scene.phase * (3 + index % 5))
            width: scene.diameter * (.7 + .2 * (index % 4))
            height: width
            radius: width / 2
            readonly property real baseX: ((index * 73 + 3) % 137) / 137 * scene.width + Math.sin(angle) * (scene.snow ? 14 : 28)
            readonly property real baseY: (scene.snow ? t : 1 - t) * (scene.height + 16) - 8
            // 接近指针时根据距离逐渐避让，离开时缓和复位。
            readonly property real dx: baseX - scene.pointerX
            readonly property real dy: baseY - scene.pointerY
            readonly property real proximity: Math.max(0, 1 - (dx*dx + dy*dy) / 14400)
            property real offsetX: dx * proximity * (.45 + seed * .42)
            property real offsetY: dy * proximity * (.45 + seed * .42)
            x: baseX + offsetX
            y: baseY + offsetY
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
