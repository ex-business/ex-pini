pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

// 只绘制本次派发中可见的相邻依赖。长链取当前节点附近的三层，完整关系仍由流程图承载。
Item {
    id: diagram
    required property var levels
    required property string currentTask
    signal picked(string task)
    readonly property var layout: {
        const center = Math.max(0, levels.findIndex(level => level.tasks.some(t => t.id === currentTask)))
        const first = Math.max(0, Math.min(center - 1, levels.length - 3))
        const columns = levels.slice(first, first + 3)
        const points = []
        columns.forEach((level, column) => {
            const all = level.tasks
            const focus = all.findIndex(t => t.id === currentTask)
            const start = Math.max(0, Math.min(focus - 1, all.length - 4))
            const tasks = all.slice(start, start + 4)
            tasks.forEach((task, i) => points.push({
                task, column, x: (column + 0.5) / columns.length,
                y: (i + 0.5) / tasks.length
            }))
        })
        return {points}
    }
    // 选中任务只切换三层可见节点。按整批最宽的并行层预留高度，避免列表从指针下滑走。
    readonly property int lanes: levels.reduce((n, level) => Math.max(n, Math.min(4, level.tasks.length)), 0)
    implicitHeight: Math.max(74, lanes * 49 + 8)
    clip: true
    Canvas {
        id: ink
        anchors.fill: parent
        readonly property var points: diagram.layout.points
        readonly property color dot: Design.Theme.divider
        readonly property color line: Design.Theme.border
        onDotChanged: requestPaint()
        onLineChanged: requestPaint()
        onPointsChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPaint: {
            const ctx = getContext("2d")
            ctx.clearRect(0, 0, width, height)
            ctx.fillStyle = dot
            for (let x = 6; x < width; x += 13)
                for (let y = 6; y < height; y += 13) ctx.fillRect(x, y, 1, 1)
            for (const b of points) {
                for (const a of points) {
                    if (a.column + 1 !== b.column || !b.task.dependencies?.includes(a.task.id)) continue
                    const mid = (a.x + b.x) * width / 2
                    ctx.strokeStyle = b.task.running ? b.task.ink : line
                    ctx.lineWidth = 1.6
                    ctx.beginPath()
                    ctx.moveTo(a.x * width, a.y * height)
                    ctx.bezierCurveTo(mid, a.y * height, mid, b.y * height, b.x * width, b.y * height)
                    ctx.stroke()
                }
            }
        }
    }
    Repeater {
        model: diagram.layout.points
        delegate: AbstractButton {
            id: point
            required property var modelData
            readonly property var entry: modelData.task
            x: Math.round(modelData.x * diagram.width - width / 2)
            y: Math.round(modelData.y * diagram.height - height / 2)
            width: 40; height: 40
            padding: 5
            Accessible.name: entry.caption
            ToolTip.delay: 550
            ToolTip.visible: hovered
            ToolTip.text: entry.caption.replace(/&/g,"&amp;").replace(/</g,"&lt;")
            background: Rectangle {
                color: Design.Theme.background
                radius: width / 2
                border.color: point.visualFocus || point.hovered ? Design.Theme.accent : point.entry.ink
                border.width: point.entry.id === diagram.currentTask ? 3 : 1
            }
            contentItem: Design.DefaultAvatar { identity: point.entry.person || point.entry.id }
            onClicked: diagram.picked(entry.id)
        }
    }
}
