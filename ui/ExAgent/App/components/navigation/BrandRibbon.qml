pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 仅在尺寸或配色变化时重绘。侧栏和消息卡片复用同一组曲线，不占用空闲帧。
Canvas {
    id: ribbon
    property bool onCover: false
    // 浅色签收摘要使用主题色纸面，审批封面和导航保留原有明暗关系。
    property bool subtle: false
    onSubtleChanged: requestPaint()
    readonly property color ribbonInk: Design.Theme.accent
    readonly property color ribbonBase: Design.Theme.railBackground
    onRibbonInkChanged: requestPaint()
    onRibbonBaseChanged: requestPaint()
    readonly property color paper: Design.Theme.coverInk
    onPaperChanged: requestPaint()
    function fold(amount) { return Qt.tint(ribbonInk, Qt.alpha(paper, subtle ? amount * 0.52 : amount)) }
    onOnCoverChanged: requestPaint()
    // 按 07 封面原稿绘制折纸和光带，窗口宽度变化时不拉伸折纸。
    function drawCover(p) {
        const scale = Math.min(width / 420, height / 189)
        p.translate(width - 420 * scale, (height - 189 * scale) / 2)
        p.scale(scale, scale)
        const wave = p.createLinearGradient(0, 0, 420, 100)
        wave.addColorStop(0, Qt.alpha(ribbonInk, 0))
        wave.addColorStop(0.31, fold(0.55))
        wave.addColorStop(0.55, fold(0.88))
        wave.addColorStop(1, fold(0.38))
        p.strokeStyle = wave
        p.lineWidth = subtle ? 1.35 : 5.96
        for (let i = 0; i < 11; ++i) {
            const offset = 5.82 * i
            p.globalAlpha = subtle ? 0.32 : 0.26 + i * 0.066
            p.beginPath()
            p.moveTo(-40, 201 + offset)
            p.bezierCurveTo(137, 209 - offset, 84, -78 + offset, 264, 54 + offset)
            p.bezierCurveTo(444, 186 + offset, 421, 186 - offset * 2, 462, 55 - offset)
            p.stroke()
        }
        p.globalAlpha = 1
        const sail = p.createLinearGradient(200, 30, 228, 132)
        sail.addColorStop(0, fold(0.98))
        sail.addColorStop(0.55, fold(0.64))
        sail.addColorStop(1, fold(0.25))
        const tail = p.createLinearGradient(228, 42, 302, 148)
        tail.addColorStop(0, fold(0.95))
        tail.addColorStop(1, fold(0.16))
        function facet(x1, y1, x2, y2, fill) {
            p.fillStyle = fill
            p.beginPath()
            p.moveTo(344, 29)
            p.lineTo(x1, y1)
            p.lineTo(x2, y2)
            p.closePath()
            p.fill()
        }
        facet(100, 93, 188, 122, sail)
        facet(188, 122, 204, 161, fold(0.05))
        facet(204, 161, 218, 117, fold(0.65))
        facet(218, 117, 294, 154, tail)
        p.strokeStyle = fold(0.95)
        p.lineWidth = 1.3
        p.beginPath()
        p.moveTo(100, 93)
        p.lineTo(344, 29)
        p.lineTo(294, 154)
        p.stroke()
        p.fillStyle = fold(0.85)
        p.beginPath()
        p.arc(322, 167, 2.5, 0, Math.PI * 2)
        p.fill()
        p.beginPath()
        p.arc(92, 61, 2, 0, Math.PI * 2)
        p.fill()
    }
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onPaint: {
        if (width <= 0 || height <= 0) return
        const p = getContext("2d")
        p.reset()
        if (onCover) drawCover(p)
        else {
            p.scale(width / 224, height / 140)
            drawRail(p)
        }
        drawStar(p)
    }
    function drawRail(p) {
        p.lineWidth = 0.65
        const gradient = p.createLinearGradient(0, 0, 224, 0)
        gradient.addColorStop(0, ribbonInk)
        gradient.addColorStop(0.55, Qt.tint(ribbonBase, Qt.alpha(ribbonInk, 0.45)))
        gradient.addColorStop(1, ribbonInk)
        p.strokeStyle = gradient
        p.globalAlpha = 0.56
        for (let i = 0; i < 18; ++i) {
            p.beginPath()
            p.moveTo(-5, 48 + i * 4.6)
            p.bezierCurveTo(83, 242 - i * 8.7, 112, -10 + i * 4.5, 233, 12 + i * 3.4)
            p.stroke()
        }
        p.globalAlpha = 1
    }
    function drawStar(p) {
        p.fillStyle = onCover ? fold(0.94) : ribbonInk
        p.beginPath()
        p.moveTo(69, 46)
        p.quadraticCurveTo(70, 54, 78, 55)
        p.quadraticCurveTo(70, 56, 69, 64)
        p.quadraticCurveTo(68, 56, 60, 55)
        p.quadraticCurveTo(68, 54, 69, 46)
        p.fill()
    }
}
