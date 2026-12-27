pragma ComponentBehavior: Bound
import QtQuick
import "WorkflowGraph.js" as Graph
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Flickable {
    id: view
    required property var graph
    required property var employees
    required property string selected
    property var progress: []
    signal inspect(string nodeId)
    readonly property var columnNodes: Graph.overviewColumn(graph.nodes || [])
    readonly property bool singleColumn: !!columnNodes
    // 多列图仅补足大字需要的列间距，节点和连线共用投影，不改冻结版本的原始位置。
    readonly property int columnWidth: Math.max(164, 24 + Design.Theme.bodySize * 9)
    readonly property int nodeWidth: singleColumn ? Math.min(424, Math.max(240, width - 96)) : columnWidth
    readonly property int nodeHeight: singleColumn ? 90 : 82
    readonly property var nodes: {
        if (columnNodes) return columnNodes
        const source = graph.nodes || []
        if (columnWidth === 164) return source
        // 保留本来就宽的间隔，避免打开详情时把另一列挤到视口外。
        const positions = [...new Set(source.map(n => n.x))].sort((a,b) => a-b)
        const mapped = new Map()
        let shift = 0
        for (let i = 0; i < positions.length; ++i) {
            if (i > 0) {
                const gap = positions[i] - positions[i-1]
                shift += Math.round(Math.max(0, Math.min(gap / 180, 1) * (columnWidth + 16) - gap))
            }
            mapped.set(positions[i], positions[i] + shift)
        }
        return source.map(n => Object.assign({}, n, {x: mapped.get(n.x)}))
    }
    readonly property var geometry: {
        // 只平移视图原点，不把缩放、选中或布局写回流程草稿。
        let minX = Infinity, minY = Infinity, maxX = 0, maxY = 0
        const byId = new Map()
        for (const n of nodes) {
            minX = Math.min(minX, n.x); minY = Math.min(minY, n.y)
            maxX = Math.max(maxX, n.x); maxY = Math.max(maxY, n.y)
            byId.set(n.id, n)
        }
        const rails = singleColumn ? Graph.overviewRails(graph.edges || [], byId) : {margin:48}
        return {x: minX - rails.margin, y: minY - 42, tracks: rails.tracks,
                w: nodes.length ? maxX - minX + nodeWidth + 2 * rails.margin : 1,
                h: nodes.length ? maxY - minY + nodeHeight + 106 : 1, byId: byId}
    }
    property real manualZoom: 0
    // 运行图默认保留可读字号，用户主动选择适合画布时才缩小到全图。
    property bool fitAll: false
    readonly property real zoom: manualZoom || ((singleColumn || progress.length) && !fitAll ? 1 : fitZoom)
    readonly property real fitZoom: Math.min(1, Math.max(0.05, Math.min(width / geometry.w, height / geometry.h)))
    function setZoom(amount) {
        const x = (contentX + width / 2 - plane.x) / zoom
        const y = (contentY + height / 2 - plane.y) / zoom
        fitAll = !amount
        manualZoom = amount ? Math.max(0.05, Math.min(2, amount)) : 0
        contentX = amount ? Math.min(Math.max(0, contentWidth - width), Math.max(0, plane.x + x * zoom - width / 2)) : 0
        contentY = amount ? Math.min(Math.max(0, contentHeight - height), Math.max(0, plane.y + y * zoom - height / 2)) : 0
    }
    function reveal(id) {
        const node = geometry.byId.get(id)
        if (!node) return
        contentX = Math.max(0, Math.min(contentWidth - width, (node.x - geometry.x + nodeWidth / 2) * zoom - width / 2))
        contentY = Math.max(0, Math.min(contentHeight - height, (node.y - geometry.y + nodeHeight / 2) * zoom - height / 2))
    }
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    contentWidth: Math.max(width, geometry.w * zoom)
    contentHeight: Math.max(height, geometry.h * zoom)
    ScrollBar.horizontal: ScrollBar {}
    ScrollBar.vertical: ScrollBar {}
    // 仅绘制当前视口的连线，避免按大画布逻辑尺寸分配整张纹理。
    Canvas {
        id: lines
        x: view.contentX; y: view.contentY
        width: view.width; height: view.height
        readonly property color stroke: Design.Theme.secondary
        readonly property color warning: Design.Theme.warning
        readonly property string linkFont: Design.Theme.captionSize + "px " + Design.Theme.font
        onLinkFontChanged: requestPaint()
        onStrokeChanged: requestPaint()
        onWarningChanged: requestPaint()
        onXChanged: requestPaint()
        onYChanged: requestPaint()
        Connections {
            target: view
            function onZoomChanged() { lines.requestPaint() }
            function onGeometryChanged() { lines.requestPaint() }
        }
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.translate(plane.x - x, plane.y - y)
            ctx.scale(view.zoom, view.zoom)
            const bounds = view.geometry
            const w = view.nodeWidth, h = view.nodeHeight
            const edges = view.graph.edges || []
            for (let i = 0; i < edges.length; ++i) {
                const edge = edges[i]
                const from = bounds.byId.get(edge.from), to = bounds.byId.get(edge.to)
                if (!from || !to) continue
                const ax = from.x - bounds.x, ay = from.y - bounds.y
                const bx = to.x - bounds.x, by = to.y - bounds.y
                // 同列回退及跨级跳转绕开中间节点，避免连线覆盖节点文字。
                if (bounds.tracks && bounds.tracks[i]) {
                    const reverseLink = by < ay
                    const port = ax + (reverseLink ? 0 : w)
                    const rail = port + (reverseLink ? -1 : 1) * bounds.tracks[i]
                    const start = ay + h/2, end = by + h/2
                    ctx.strokeStyle = reverseLink ? warning : stroke
                    ctx.lineWidth = 1.2
                    ctx.setLineDash(reverseLink ? [5,4] : [])
                    ctx.beginPath(); ctx.moveTo(port,start); ctx.lineTo(rail,start)
                    ctx.lineTo(rail,end); ctx.lineTo(port,end); ctx.stroke()
                    ctx.setLineDash([])
                    const tip = port + (reverseLink ? -6 : 6)
                    ctx.beginPath(); ctx.moveTo(tip,end-4); ctx.lineTo(port,end); ctx.lineTo(tip,end+4); ctx.stroke()
                    if (edge.label) {
                        ctx.fillStyle = ctx.strokeStyle; ctx.font = lines.linkFont
                        // 文字沿轨道排列，不缩小字形，完整条件仍可在详情中读取。
                        ctx.save()
                        ctx.translate(rail, (start+end)/2)
                        ctx.rotate(-Math.PI/2)
                        ctx.textAlign = "center"
                        const chars = Array.from(edge.label)
                        ctx.fillText(chars.length > 8 ? chars.slice(0,7).join("") + "…" : edge.label, 0, -5)
                        ctx.restore()
                    }
                    continue
                }
                const horizontal = Math.abs(bx-ax) >= w + 16
                const reverse = horizontal ? bx < ax : by < ay
                const dx = horizontal ? (reverse ? -1 : 1) : 0
                const dy = horizontal ? 0 : (reverse ? -1 : 1)
                // 跨列分支的进出线分开接入，避免汇合虚线盖住前向箭头。
                const portOffset = horizontal ? Math.sign(by - ay) * 10 : 0
                const sx = ax + w * (1+dx)/2, sy = ay + h * (1+dy)/2 + portOffset
                const tx = bx + w * (1-dx)/2, ty = by + h * (1-dy)/2 - portOffset
                const mx = (sx+tx)/2, my = (sy+ty)/2
                ctx.strokeStyle = reverse ? warning : stroke
                ctx.fillStyle = ctx.strokeStyle
                ctx.lineWidth = 1.3 / Math.max(0.6, view.zoom)
                ctx.setLineDash(reverse ? [5,4] : [])
                ctx.beginPath()
                ctx.moveTo(sx,sy)
                if (horizontal) { ctx.lineTo(mx,sy); ctx.lineTo(mx,ty) }
                else { ctx.lineTo(sx,my); ctx.lineTo(tx,my) }
                ctx.lineTo(tx,ty); ctx.stroke()
                ctx.setLineDash([])
                ctx.beginPath()
                ctx.moveTo(tx-7*dx+4*dy,ty-7*dy-4*dx)
                ctx.lineTo(tx,ty)
                ctx.lineTo(tx-7*dx-4*dy,ty-7*dy+4*dx)
                ctx.stroke()
                if (edge.label) {
                    ctx.font = lines.linkFont
                    ctx.fillText(edge.label.length > 14 ? edge.label.slice(0,13) + "…" : edge.label, mx+5, my-5)
                }
            }
        }
    }
    Item {
        id: plane
        width: view.geometry.w; height: view.geometry.h
        x: (view.contentWidth - width * view.zoom) / 2
        y: view.singleColumn ? 0 : (view.contentHeight - height * view.zoom) / 2
        scale: view.zoom; transformOrigin: Item.TopLeft
        Repeater {
            model: view.nodes
            delegate: ItemDelegate {
                id: tile
                readonly property var step: view.progress.find(p => p.id === tile.modelData.id)
                required property var modelData
                x: modelData.x - view.geometry.x
                y: modelData.y - view.geometry.y
                width: view.nodeWidth; height: view.nodeHeight
                // 固定行高内，大字号优先展示标题和运行状态，其余信息可悬停查看。
                readonly property bool condensed: !view.singleColumn && Design.Theme.bodySize > 15
                padding: view.singleColumn ? 12 : 6
                ToolTip.visible: hovered && (condensed || titleLabel.truncated || ownerLabel.truncated || detailLabel.truncated)
                // 长提示词只预览开头，完整内容仍可从节点详情读取。
                ToolTip.text: [titleLabel.text, ownerLabel.text,
                    detailLabel.text.length > 180 ? detailLabel.text.slice(0, 180) + "…" : detailLabel.text].filter(Boolean).join("\n")
                    .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
                Accessible.description: [ownerLabel.text, detailLabel.text].filter(Boolean).join(" · ")
                horizontalPadding: view.singleColumn ? 20 : 12
                activeFocusOnTab: true
                Accessible.name: modelData.name
                Accessible.role: Accessible.Button
                Accessible.onPressAction: clicked()
                onClicked: view.inspect(modelData.id)
                onVisualFocusChanged: if (visualFocus) view.reveal(modelData.id)
                background: Rectangle {
                    radius: Design.Theme.controlRadius
                    color: tile.modelData.id === view.selected ? Design.Theme.selected : view.singleColumn ? Design.Theme.background : Design.Theme.sidebar
                    border.color: tile.hovered || tile.visualFocus || tile.modelData.id === view.selected ? Design.Theme.accent : Design.Theme.border
                }
                contentItem: RowLayout {
                    spacing: 12
                    ColumnLayout {
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        spacing: view.singleColumn ? 4 : 2
                        Design.InterfaceLabel {
                            id: titleLabel
                            Layout.fillWidth: true; text: tile.modelData.name; textFormat: Text.PlainText
                            font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium; elide: Text.ElideRight; color: Design.Theme.text
                        }
                        Design.InterfaceLabel {
                            id: ownerLabel
                            visible: !tile.condensed || !detailLabel.visible
                            Layout.fillWidth: true; textFormat: Text.PlainText; font.pixelSize: Design.Theme.captionSize
                            text: tile.modelData.kind === 1 ? view.employees.find(e => e.id === tile.modelData.employee)?.name || Design.UiText.get("未配置员工")
                                : Design.UiText.get(["","","条件分支","并行","循环","人工审批","结束"][tile.modelData.kind] || "节点")
                            color: Design.Theme.secondary; elide: Text.ElideRight
                        }
                        Design.InterfaceLabel {
                            id: detailLabel
                            Layout.fillWidth: true; visible: !!text && !view.singleColumn && (!tile.condensed || !!view.progress.length); textFormat: Text.PlainText
                            text: view.progress.length ? Design.UiText.get(tile.step?.status || "") : tile.modelData.prompt || ""; color: Graph.progressColor(tile.step, Design.Theme); elide: Text.ElideRight; font.pixelSize: Design.Theme.captionSize
                        }
                    }
                    Design.InterfaceLabel {
                        visible: view.singleColumn && !!text
                        text: Design.UiText.get(tile.step?.status || "")
                        font.pixelSize: Design.Theme.bodySize
                        color: Graph.progressColor(tile.step, Design.Theme)
                    }
                }
            }
        }
    }
}
