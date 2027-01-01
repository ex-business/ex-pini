pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtCore as Core
import ExAgent.App as Design

// 布局仅记录组件编号、顺序和跨度，不持有项目数据，也不触发项目操作。
Flickable {
    id: board
    property bool editing: false
    property bool reduced: false
    property Component tileContent
    property color mutedInk: Design.Theme.secondary
    property color accentInk: Design.Theme.accent
    signal layoutReset()

    readonly property var titles: ["项目经理", "项目进度", "团队协作", "任务依赖", "成果预览", "资源用量", "待办审批", "快捷操作"]
    readonly property int columns: width >= 880 ? 3 : width >= 640 ? 2 : 1
    readonly property int gap: width >= 1100 && height >= 630 ? 18 : 14
    readonly property real pitchX: (width + gap) / columns
    readonly property real pitchY: Math.max(Math.max(162, Design.Theme.bodySize*11) + gap, Math.min(292 + gap, (height + gap) / 3))
    property var saved: defaults()
    property var preview: null
    readonly property var layout: arrange(preview || saved)
    property var gesture: null
    property point pointer
    property bool tileDragging: false
    readonly property bool animate: transitionTimer.running && !reduced && Design.Theme.motionEnabled

    clip: true
    acceptedButtons: Qt.NoButton
    boundsBehavior: Flickable.StopAtBounds
    flickableDirection: Flickable.VerticalFlick
    contentWidth: width
    // 试排期间保留原滚动范围，拖回起点或按 Esc 时不会因页面缩短丢失位置。
    contentHeight: Math.max(height, layout.height, gesture ? gesture.layout.height : 0)
    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
    Core.Settings { id: prefs; category: "PiniGlassGrid08" }
    Timer { id: transitionTimer; interval: 220 }

    ToolTip {
        id: feedback
        parent: board
        x: (board.width - width) / 2
        y: 12
        timeout: 1700
    }

    function defaults() {
        return { order: titles.map((_, i) => i), sizes: titles.map((_, i) => [i === 0 ? 2 : 1, 1]) }
    }
    Component.onCompleted: {
        const raw = prefs.value("layout", "")
        if (!raw) return
        // 读入前验证完整编号和跨度，避免旧配置造成重复卡片或空白工作台。
        try {
            const data = JSON.parse(raw)
            if (Array.isArray(data.order) && data.order.length > 0
                    && new Set(data.order).size === data.order.length
                    && data.order.every(i => Number.isInteger(i) && i >= 0 && i < titles.length)
                    && Array.isArray(data.sizes) && data.sizes.length === titles.length
                    && data.sizes.every(s => Array.isArray(s) && s.length === 2 && s.every(v => v === 1 || v === 2))) {
                saved = data
                return
            }
        } catch (error) {
            console.warn("工作台布局解析失败，使用初始布局", error.message)
            return
        }
        console.warn("工作台布局编号或尺寸无效，使用初始布局")
    }
    function save(next) {
        transitionTimer.restart()
        saved = next
        prefs.setValue("layout", JSON.stringify(next))
        prefs.sync()
    }

    // 按行就近补空。窄窗只收起可见跨度，窗口恢复时仍使用用户设置的宽度。
    function arrange(plan) {
        const used = [], cells = []
        let rows = 0
        for (const id of plan.order) {
            const w = Math.min(columns, plan.sizes[id][0]), h = plan.sizes[id][1]
            const mask = (1 << w) - 1
            for (let slot = 0; ; ++slot) {
                const x = slot % columns, y = Math.floor(slot / columns)
                const bits = mask << x
                if (x + w > columns || (used[y] & bits) || (h === 2 && (used[y+1] & bits))) continue
                used[y] |= bits
                if (h === 2) used[y+1] |= bits
                const left = Math.round(x * pitchX), top = Math.round(y * pitchY)
                cells[id] = Qt.rect(left, top, Math.max(0, Math.round((x+w) * pitchX) - gap - left),
                                    Math.round((y+h) * pitchY) - gap - top)
                rows = Math.max(rows, y+h)
                break
            }
        }
        return { cells, height: Math.round(rows * pitchY) - gap }
    }
    function reveal(id, bottom) {
        const rect = layout.cells[id]
        if (!rect || gesture) return
        const top = rect.height > height && bottom ? rect.y + rect.height - height : rect.y
        const end = Math.min(top + height, rect.y + rect.height)
        contentY = Math.min(contentHeight - height, Math.max(end - height, Math.min(contentY, top)))
    }
    function setShown(id, shown) {
        if (shown === saved.order.includes(id) || (!shown && saved.order.length === 1)) return
        const order = shown ? saved.order.concat(id) : saved.order.filter(i => i !== id)
        save({ order, sizes: saved.sizes })
        if (shown) reveal(id, false)
        else returnToBounds()
    }
    function addMenu() {
        finish(false)
        library.popup(board, Math.max(0, width - library.width), 0)
    }
    function swapPlan(id, target) {
        const order = saved.order.slice()
        order[order.indexOf(id)] = target
        order[saved.order.indexOf(target)] = id
        const candidate = { order, sizes: saved.sizes }
        const before = gesture ? gesture.layout.cells : arrange(saved).cells
        const from = before[id], destination = before[target]
        const after = arrange(candidate).cells[id]
        if (from.x !== after.x || from.y !== after.y) return candidate
        // 混合跨度会被自动补空放回原位。保持尺寸，选择最接近目标的插入位置。
        const remaining = saved.order.filter(i => i !== id)
        const distance = r => Math.abs(r.x-destination.x)/pitchX + Math.abs(r.y-destination.y)/pitchY
        let best = distance(from), next = null
        for (let index = 0; index <= remaining.length; index++) {
            const alternate = { order: remaining.slice(), sizes: saved.sizes }
            alternate.order.splice(index, 0, id)
            const score = distance(arrange(alternate).cells[id])
            if (score < best) { next = alternate; best = score }
        }
        // 目标放不下时保持原顺序，松手回弹，避免写入不可见的换位。
        return next
    }
    function sizePlan(id, w, h) {
        const sizes = saved.sizes.slice()
        sizes[id] = [Math.max(1, Math.min(2, w)), Math.max(1, Math.min(2, h))]
        return { order: saved.order, sizes }
    }
    function resizeTile(id, w, h) {
        const next = sizePlan(id, w, h)
        if (next.sizes[id][0] === saved.sizes[id][0] && next.sizes[id][1] === saved.sizes[id][1]) return
        save(next)
        reveal(id, true)
    }
    function arrow(id, resizing, key) {
        const dx = Number(key === Qt.Key_Right) - Number(key === Qt.Key_Left)
        const dy = Number(key === Qt.Key_Down) - Number(key === Qt.Key_Up)
        if (gesture || (!dx && !dy)) return false
        if (resizing) {
            if (columns === 1 && dx) {
                feedback.show(Design.UiText.get("单列仅可调整高度，拉宽窗口可调整宽度"))
                return true
            }
            const size = saved.sizes[id]
            resizeTile(id, size[0] + dx, size[1] + dy)
            return true
        }
        // 大卡片可能跨行或跨列，优先选择方向一致、中心偏移较小的相邻组件。
        const a = layout.cells[id]
        let best = Infinity, target = id
        for (const other of saved.order) {
            const b = layout.cells[other]
            const x = b.x - a.x + (b.width - a.width) / 2
            const y = b.y - a.y + (b.height - a.height) / 2
            const distance = x * dx + y * dy
            const score = distance + 2 * Math.abs(x * dy - y * dx)
            if (distance <= 0 || score >= best) continue
            best = score
            target = other
        }
        if (target !== id) {
            const plan = swapPlan(id, target)
            if (!plan) return false
            save(plan)
            reveal(id, false)
        }
        return true
    }

    function begin(id, resizing, point) {
        cancelFlick()
        pointer = point
        gesture = { id, resizing, start: point, scroll: contentY, layout: layout, target: id }
    }
    function track(point) {
        const g = gesture
        if (!g) return
        pointer = point
        const dx = point.x - g.start.x, dy = point.y - g.start.y + contentY - g.scroll
        if (!tileDragging && dx * dx + dy * dy < 25) return
        if (!tileDragging && g.resizing && columns === 1 && Math.abs(dx) > Math.abs(dy))
            feedback.show(Design.UiText.get("单列仅可调整高度，拉宽窗口可调整宽度"))
        tileDragging = true
        if (g.resizing) {
            const size = saved.sizes[g.id]
            const next = sizePlan(g.id, size[0] + (columns === 1 ? 0 : Math.round(dx / pitchX)),
                                  size[1] + Math.round(dy / pitchY))
            const old = (preview || saved).sizes[g.id], value = next.sizes[g.id]
            if (value[0] === old[0] && value[1] === old[1]) return
            transitionTimer.restart()
            preview = value[0] === size[0] && value[1] === size[1] ? null : next
            return
        }
        // 始终命中按下时的格子，从原顺序试排，避免让位后的卡片在指针下反复交换。
        for (const id of saved.order) {
            const slot = g.layout.cells[id]
            if (point.x < slot.x || point.x >= slot.x + slot.width
                    || point.y + contentY < slot.y || point.y + contentY >= slot.y + slot.height) continue
            if (id === g.target) return
            g.target = id
            transitionTimer.restart()
            preview = id === g.id ? null : swapPlan(g.id, id)
            return
        }
    }
    function finish(commit) {
        if (!gesture) return
        if (tileDragging) transitionTimer.restart()
        if (commit && preview) save(preview)
        if (!commit) contentY = gesture.scroll
        preview = null
        tileDragging = false
        gesture = null
        returnToBounds()
    }
    onWidthChanged: finish(false)
    onHeightChanged: finish(false)
    onEditingChanged: finish(false)
    onVisibleChanged: if (!visible) { finish(false); feedback.close() }
    Window.onActiveChanged: if (!Window.active) finish(false)
    Keys.onShortcutOverride: event => { if (gesture && event.key === Qt.Key_Escape) event.accepted = true }
    Keys.onEscapePressed: event => { event.accepted = !!gesture; finish(false) }

    Timer {
        interval: 16
        repeat: true
        running: board.tileDragging
        onTriggered: {
            if (board.pointer.x < 0 || board.pointer.x > board.width) return
            const y = board.pointer.y, edge = Math.min(54, board.height / 5)
            const distance = y < edge ? y - edge : Math.max(0, y - board.height + edge)
            const step = Math.max(-14, Math.min(14, Math.round(distance * 0.28)))
            const next = Math.max(0, Math.min(board.contentHeight - board.height, board.contentY + step))
            if (next === board.contentY) return
            board.contentY = next
            board.track(board.pointer)
        }
    }

    component Grip: MouseArea {
        required property var grid
        required property int number
        property bool resizing: false
        property bool blank: false
        activeFocusOnTab: !blank
        preventStealing: true
        hoverEnabled: true
        cursorShape: resizing ? (grid.columns === 1 ? Qt.SizeVerCursor : Qt.SizeFDiagCursor) : pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
        Accessible.ignored: blank
        Accessible.role: Accessible.Grip
        Accessible.name: Design.UiText.format(resizing ? "调整%1尺寸" : "移动%1", [Design.UiText.get(grid.titles[number])])
        ToolTip.text: Design.UiText.get(!resizing ? "拖动或按方向键换位"
                      : grid.columns === 1 ? "单列仅可调整高度，拉宽窗口可调整宽度" : "拖动或按方向键调整尺寸")
        ToolTip.visible: !blank && containsMouse && !grid.gesture
        ToolTip.delay: 500
        onActiveFocusChanged: if (activeFocus && !blank) grid.reveal(number, resizing)
        onPressed: mouse => {
            grid.begin(number, resizing, mapToItem(grid, mouse.x, mouse.y))
            forceActiveFocus(Qt.MouseFocusReason)
        }
        onPositionChanged: mouse => { if (pressed) grid.track(mapToItem(grid, mouse.x, mouse.y)) }
        onReleased: mouse => { grid.track(mapToItem(grid, mouse.x, mouse.y)); grid.finish(true) }
        onCanceled: grid.finish(false)
        Keys.onPressed: event => { if (event.modifiers === Qt.NoModifier) event.accepted = grid.arrow(number, resizing, event.key) }
        Rectangle {
            anchors.fill: parent
            visible: !parent.blank
            radius: 8
            color: parent.containsMouse ? Qt.alpha(parent.grid.accentInk, 0.1) : "transparent"
            border.color: parent.activeFocus ? parent.grid.accentInk : "transparent"
        }
    }
    Rectangle {
        readonly property var cell: board.gesture ? board.layout.cells[board.gesture.id] : null
        visible: board.tileDragging && !board.gesture.resizing
        x: cell ? cell.x : 0
        y: cell ? cell.y : 0
        width: cell ? cell.width : 0
        height: cell ? cell.height : 0
        radius: 21
        color: Qt.alpha(board.accentInk, 0.09)
        border.color: Qt.alpha(board.accentInk, 0.55)
    }
    Repeater {
        model: board.titles.length
        delegate: Item {
            id: card
            required property int index
            readonly property var cell: board.layout.cells[index]
            readonly property bool held: board.tileDragging && board.gesture.id === index
            readonly property bool floating: held && !board.gesture.resizing
            readonly property bool handles: board.editing || hover.hovered || grip.activeFocus || corner.activeFocus || held
            visible: !!cell
            x: floating ? board.gesture.layout.cells[index].x + board.pointer.x - board.gesture.start.x : cell ? cell.x : 0
            y: floating ? board.gesture.layout.cells[index].y + board.pointer.y - board.gesture.start.y
                          + board.contentY - board.gesture.scroll : cell ? cell.y : 0
            width: cell ? cell.width : 0
            height: cell ? cell.height : 0
            z: held ? 2 : 0
            scale: floating && !board.reduced && Design.Theme.motionEnabled ? 1.015 : 1
            Design.GlassMotion on x { enabled: board.animate && !card.floating }
            Design.GlassMotion on y { enabled: board.animate && !card.floating }
            Design.GlassMotion on width { enabled: board.animate }
            Design.GlassMotion on height { enabled: board.animate }
            HoverHandler { id: hover }
            // 空白拖动层在内容下方，卡片内的审批、跳转等按钮仍由原控件处理。
            Grip { anchors.fill: parent; grid: board; number: card.index; blank: true }
            Loader {
                id: content
                anchors.fill: parent
                active: !!card.cell
                sourceComponent: board.tileContent
                Binding { target: content.item; property: "tileId"; value: card.index; when: !!content.item }
            }
            Rectangle {
                anchors.fill: parent
                visible: board.editing || card.held
                radius: 21
                color: "transparent"
                border.width: card.held ? 2 : 1
                border.color: Qt.alpha(board.accentInk, card.held ? 0.95 : 0.55)
            }
            Grip {
                id: grip
                grid: board
                number: card.index
                width: 28; height: 28
                anchors.right: options.left; anchors.rightMargin: 3
                anchors.verticalCenter: options.verticalCenter
                opacity: card.handles ? 1 : 0
                Grid {
                    anchors.centerIn: parent
                    columns: 2; spacing: 2.5
                    Repeater { model: 6; Rectangle { width: 2.5; height: 2.5; radius: 1.25; color: board.mutedInk } }
                }
            }
            Design.IconButton {
                id: options
                width: 28; height: 28
                anchors.right: parent.right; anchors.rightMargin: 14
                y: 15
                enabled: !board.editing || board.saved.order.length > 1
                iconName: board.editing ? "close" : "dots"
                iconColor: board.editing ? Design.Theme.danger : board.mutedInk
                tooltip: Design.UiText.format(board.editing ? "隐藏%1" : "%1选项", [Design.UiText.get(board.titles[card.index])])
                onActiveFocusChanged: if (activeFocus) board.reveal(card.index, false)
                onClicked: {
                    if (board.editing) board.setShown(card.index, false)
                    else {
                        sizesMenu.tileId = card.index
                        sizesMenu.popup(options, width - sizesMenu.width, height)
                    }
                }
            }
            Grip {
                id: corner
                grid: board
                number: card.index
                resizing: true
                width: 24; height: 24
                anchors.right: parent.right; anchors.rightMargin: 3
                anchors.bottom: parent.bottom; anchors.bottomMargin: 3
                opacity: card.handles ? 1 : 0
                Repeater {
                    model: 2
                    Rectangle {
                        required property int index
                        width: index ? 7 : 13; height: 1.6
                        x: index ? 11 : 6; y: index ? 14 : 12
                        radius: 1
                        rotation: -45
                        color: board.mutedInk
                    }
                }
            }
        }
    }
    Design.ContextMenu {
        id: sizesMenu
        property int tileId: 0
        Instantiator {
            model: 4
            delegate: Design.ContextMenuItem {
                required property int index
                readonly property int w: index % 2 + 1
                readonly property int h: Math.floor(index / 2) + 1
                readonly property var size: board.saved.sizes[sizesMenu.tileId]
                // 单列只改高度。回到宽窗后沿用每个组件原有的跨度。
                readonly property bool narrow: board.columns === 1
                visible: !narrow || w === 1
                enabled: visible
                iconName: (narrow || w === size[0]) && h === size[1] ? "check" : "grid"
                text: narrow ? Design.UiText.get(h === 1 ? "单列 · 标准高度" : "单列 · 双倍高度")
                             : Design.UiText.format("尺寸  %1 × %2", [w, h])
                onTriggered: board.resizeTile(sizesMenu.tileId, narrow ? size[0] : w, h)
            }
            onObjectAdded: (index, object) => sizesMenu.insertItem(index, object)
            onObjectRemoved: (index, object) => sizesMenu.removeItem(object)
        }
        MenuSeparator {}
        Design.ContextMenuItem {
            enabled: board.saved.order.length > 1
            text: Design.UiText.get(enabled ? "从工作台隐藏" : "工作台至少保留一个组件")
            iconName: "close"
            onTriggered: board.setShown(sizesMenu.tileId, false)
        }
    }
    Design.ContextMenu {
        id: library
        Instantiator {
            model: board.titles.length
            delegate: Design.ContextMenuItem {
                required property int index
                readonly property bool shown: board.saved.order.includes(index)
                enabled: !shown || board.saved.order.length > 1
                text: Design.UiText.get(board.titles[index])
                shortcutLabel: Design.UiText.get(!enabled ? "至少保留一个" : shown ? "隐藏" : "添加")
                iconName: shown ? "check" : "plus"
                Accessible.name: text + " " + shortcutLabel
                onTriggered: board.setShown(index, !shown)
            }
            onObjectAdded: (index, object) => library.insertItem(index, object)
            onObjectRemoved: (index, object) => library.removeItem(object)
        }
        MenuSeparator {}
        Design.ContextMenuItem {
            text: Design.UiText.get("恢复初始布局")
            iconName: "undo"
            onTriggered: {
                board.save(board.defaults())
                board.contentY = 0
                board.layoutReset()
                feedback.show(Design.UiText.get("已恢复初始布局"))
            }
        }
    }
}
