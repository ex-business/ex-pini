pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design
import "WorkflowGraph.js" as Graph

// 只在悬停期间读取当前会话和需求已有的状态，不额外请求 Runtime。
Item {
    id: pet
    required property var agent
    required property var delivery
    enum BatchState { BatchRunning = 1, BatchCompleted = 4 }
    enum Pose { Idle, Work, Run, Done }
    readonly property var batch: delivery?.batch || ({})
    readonly property bool waiting: !!batch.id && (!!batch.deliveryGate || !!delivery.gates.length || !!delivery.attention)
    readonly property int pose: {
        if (agent?.stopping || agent?.approval?.token) return PiniMascot.Idle
        if (agent?.busy) return PiniMascot.Work
        if (!batch.id || batch.deliveryOutcome === Graph.Deferred) return PiniMascot.Idle
        // 完成只认原批次的终态；暂停、待核对、取消都不从 busy 变化推断成功。
        if (batch.state === PiniMascot.BatchCompleted) return PiniMascot.Done
        if (batch.state !== PiniMascot.BatchRunning) return PiniMascot.Idle
        if (delivery.rows.some(t => [Graph.TaskStarting, Graph.TaskRunning].includes(t.state)))
            return PiniMascot.Run
        return waiting ? PiniMascot.Idle : PiniMascot.Run
    }
    readonly property string caption: {
        if (agent?.stopping) return Design.UiText.get("正在停止")
        if (agent?.approval?.token) return Design.UiText.get("待审批")
        if (pose === PiniMascot.Work) return Design.UiText.get("干活中")
        if (pose === PiniMascot.Run) return Design.UiText.get("运行中")
        if (batch.id && batch.state === PiniMascot.BatchRunning && delivery.attention && !batch.deliveryGate && !delivery.gates.length)
            return Design.UiText.get("需要你处理")
        return batch.id ? delivery.phase : Design.UiText.get("空闲")
    }
    readonly property string artwork: ["idle", "work", "run", "done"][pose]
    readonly property bool motion: visible && !!Window.window?.active && Design.Theme.motionEnabled && Design.InteractionMotion.allowed
    implicitWidth: Math.max(116, label.implicitWidth + 32)
    implicitHeight: 136
    Accessible.name: "Pini · " + caption
    Accessible.role: Accessible.StaticText

    // 四种姿态共用一个时间轴；图层只变换位置和透明度，不逐帧重载 SVG。
    property real phase: 0
    readonly property real beat: motion ? (1 - Math.cos(phase * Math.PI * 2)) / 2 : 0
    readonly property bool running: pose === PiniMascot.Run
    readonly property bool typing: pose === PiniMascot.Work
    readonly property bool cheering: pose === PiniMascot.Done
    NumberAnimation on phase {
        from: 0; to: 1
        running: pet.motion
        duration: pet.running ? 360 : pet.typing ? 440 : pet.cheering ? 1200 : 2600
        loops: Animation.Infinite
    }
    component Layer: Image {
        anchors.fill: parent
        sourceSize: Qt.size(256,256)
        smooth: true
        mipmap: true
    }
    // 两只脚绕各自的髋部反向摆动，身体与尾巴保持原始比例。
    component Boot: Layer {
        required property int side
        visible: pet.running
        source: visible ? "../assets/pini/run-legs.svg" : ""
        transform: [
            Rotation {
                origin.x: 42; origin.y: 80
                angle: parentBoot.side * (pet.motion ? Math.cos(pet.phase * Math.PI * 2) * 48 : 42)
            },
            Translate { x: parentBoot.side > 0 ? 15 : 0 }
        ]
        id: parentBoot
    }
    Rectangle {
        anchors.fill: parent
        color: Design.Theme.surface
        border.color: Design.Theme.divider
        radius: 10
    }
    Rectangle {
        width: 56 - pet.beat * (pet.cheering ? 12 : 4); height: 7; radius: 4
        color: Qt.alpha(Design.Theme.text, 0.11)
        anchors.horizontalCenter: parent.horizontalCenter
        y: 99
    }
    Item {
        width: 104; height: 104
        anchors.horizontalCenter: parent.horizontalCenter
        y: 8 - pet.beat * (pet.running ? 4 : pet.cheering ? 8 : pet.typing ? 1 : 2)
        Boot { side: -1 }
        Boot { side: 1 }
        Layer { source: "../assets/pini/" + pet.artwork + "-body.svg" }
        Layer {
            source: "../assets/pini/" + pet.artwork + "-fx.svg"
            opacity: pet.typing ? 1 : 1 - pet.beat * 0.55
            transform: [
                Translate { x: pet.running ? -pet.beat * 4 : 0 },
                Rotation {
                    origin.x: 46; origin.y: 73
                    angle: pet.typing && pet.motion ? Math.sin(pet.phase * Math.PI * 2) * 7 : 0
                }
            ]
        }
    }
    Rectangle {
        anchors.bottom: parent.bottom
        anchors.horizontalCenter: parent.horizontalCenter
        width: label.implicitWidth + 24; height: 26; radius: 13
        anchors.bottomMargin: 4
        color: "transparent"
        Text {
            id: label
            anchors.centerIn: parent
            text: pet.caption
            textFormat: Text.PlainText
            font.family: Design.Theme.font; font.pixelSize: 12; font.weight: Font.Medium
            color: Design.Theme.text
        }
    }
}
