pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.Chat
import ExAgent.App as Design

// 聊天内使用统一文档选区，其他场景保留原生编辑器选择。
FocusScope {
    id: root
    property string text: ""
    property alias textFormat: editor.textFormat
    property alias wrapMode: editor.wrapMode
    property alias color: editor.color
    property alias font: editor.font
    property color selectionColor: Design.Theme.tokens.panelHighlight
    property color selectedTextColor: Design.Theme.tokens.panelHighlightedText
    property bool hasTables: false
    // 原生编辑器在跨格时把端点吸附到单元格。显示、引用和聊天模型都使用吸附后的矩形。
    readonly property var cells: !hasTables || editor.selectionStart === editor.selectionEnd ? null :
        TextSelectionRules.tableSelection(editor.textDocument, editor.selectionStart, editor.selectionEnd)
    readonly property bool selectingCells: !!cells?.rows?.length
    readonly property int length: editor.length
    readonly property int selectionStart: editor.selectionStart
    readonly property int selectionEnd: editor.selectionEnd
    readonly property int selectionLength: editor.selectionEnd - editor.selectionStart
    property Flickable selectionView: null
    property int dragAnchor: 0
    property var selectionManager: null
    property string messageId: ""
    property int blockIndex: 0
    property bool projectingSelection: false
    // 选词拖动只复用纯文本快照，不在每次鼠标移动时复制整个富文本。
    readonly property string selectionText: {
        const source = editor.text
        return source.length ? editor.getText(0, editor.length).replace(/[\u2028\u2029]/g, "\n") : ""
    }
    // 已由预览栏确定宽度时，避免先对整份富文本做一次不换行的自然宽度测量。
    property bool fixedViewport: false
    implicitWidth: fixedViewport ? 0 : editor.implicitWidth
    implicitHeight: editor.implicitHeight
    activeFocusOnTab: true
    signal linkActivated(string link)
    signal tapped()
    function clearSelection() { editor.deselect() }
    // 查询位置只用于工作区滚动映射，不改变选择或焦点。
    function ensureTextLayout() { editor.ensurePolished() }
    function positionAt(x, y) { return editor.positionAt(x,y) }
    function positionToRectangle(position) {
        // 显式依赖排版尺寸，分栏变宽或字体变化后重新计算表格装饰线的位置。
        if (editor.width <= 0 || editor.implicitHeight <= 0) return Qt.rect(0, 0, 0, 0)
        return editor.positionToRectangle(position)
    }
    function selectedContent() {
        if (!hasTables) return editor.selectedText
        if (!selectingCells) {
            // 正文连表格全选时，Qt 的框架分隔符不可直接引用。聊天跨块沿用模型的制表符。
            return root.selectionText.substring(selectionStart, selectionEnd)
                .replace(/\ufdd0/g, root.selectionManager ? "\t" : "\n").replace(/\ufdd1/g, "\n")
        }
        // 保持与 Qt 原生复制的表格纯文本一致，换行分隔各格，保留空格和空单元格。
        const parts = []
        const raw = root.selectionText
        for (const row of cells.rows)
            parts.push(raw.substring(row.x, row.y))
        return "\n" + parts.join("\n").replace(/\ufdd0/g, "\n") + "\n"
    }
    // 表格末行以最高列收尾。分隔线和选区共用同一换行后的高度。
    function rowBottom(ends, padding) {
        let bottom = 0
        for (const end of ends) {
            if (end < 0 || end > editor.length) return 0
            const rect = positionToRectangle(end)
            if (rect.height <= 0) return 0
            bottom = Math.max(bottom, rect.y + rect.height)
        }
        return bottom > 0 ? Math.round(bottom + padding) : 0
    }
    function syncKeyboardSelection() {
        if (!selectionManager || projectingSelection) return
        // 原生键盘处理完成后再同步，不能把跨消息投影误当成新的局部选择。
        const anchor = editor.cursorPosition === editor.selectionStart ? editor.selectionEnd : editor.selectionStart
        SelectionCoordinator.activate(selectionManager.document)
        selectionManager.document.select(messageId, blockIndex, anchor, messageId, blockIndex, editor.cursorPosition)
    }
    function hoverCursor(x, y) {
        if (editor.linkAt(x, y)) return Qt.PointingHandCursor
        // 悬停只决定光标，不缩小拖选区域；离开实际文字排版范围立即恢复箭头。
        return TextSelectionRules.containsText(editor.textDocument, x, y) ? Qt.IBeamCursor : Qt.ArrowCursor
    }
    onActiveFocusChanged: if (activeFocus && !root.selectionManager) SelectionCoordinator.activate(root)
    onSelectionLengthChanged: {
        if (root.selectionManager) return
        if (editor.activeFocus && selectionLength > 0) SelectionCoordinator.activate(root)
        SelectionCoordinator.changed(root)
    }
    // 只画一个不接管手势的底色。换宽、换字号后按实际列宽重算，避免按字符顺序串到邻列。
    Loader {
        active: root.selectingCells
        sourceComponent: Rectangle {
            id: band
            radius: 3
            color: Qt.alpha(Design.Theme.accent, Design.Theme.dark ? 0.28 : 0.15)
            function measure() {
                if (!root.selectingCells) return
                root.ensureTextLayout()
                updateBounds(TextSelectionRules.tableSelection(editor.textDocument, editor.selectionStart, editor.selectionEnd))
            }
            function updateBounds(area) {
                if (!area?.rows) { height = 0; return }
                const bottom = area.next >= 0 ? Math.round(root.positionToRectangle(area.next).y - area.padding)
                                              : root.rowBottom(area.ends, area.padding)
                x = Math.max(0, Math.round(area.left))
                y = Math.max(0, Math.round(root.positionToRectangle(area.first).y - area.padding))
                width = Math.max(0, Math.min(editor.width, Math.round(area.right)) - x)
                height = Math.max(0, bottom - y)
            }
            Component.onCompleted: updateBounds(root.cells)
            Connections {
                target: root
                function onCellsChanged() { band.updateBounds(root.cells) }
                function onWidthChanged() { Qt.callLater(band.measure) }
                function onImplicitHeightChanged() { Qt.callLater(band.measure) }
                function onFontChanged() { Qt.callLater(band.measure) }
            }
        }
    }
    TextEdit {
        id: editor
        // QTextDocument 导出的默认链接蓝按主题替换，仅影响显示，不改写原文。
        text: root.textFormat === TextEdit.RichText ? root.text.replace(/(<a\b[^>]*>\s*<span\b[^>]*style=")([^"]*)(")/gi, (match, start, style, end) => start + style.replace(/(^|;)\s*color:\s*#0000ff(?=;|$)/gi, "$1color:" + Design.Theme.accent) + end) : root.text
        width: parent.width
        readOnly: true
        cursorVisible: false
        // 聊天内左键交给跨消息手势层，聊天外仍由 TextEdit 原生拖选。
        selectByMouse: !root.selectionManager
        mouseSelectionMode: TextEdit.SelectCharacters
        selectByKeyboard: true
        persistentSelection: true
        focus: true
        wrapMode: TextEdit.Wrap
        color: Design.Theme.text
        selectionColor: root.selectingCells ? "transparent" : root.selectionColor
        selectedTextColor: root.selectingCells ? "transparent" : root.selectedTextColor
        font.family: Design.Theme.font
        font.pixelSize: Design.Theme.bodySize
        Accessible.name: root.Accessible.name
        onLinkActivated: (link) => root.linkActivated(link)
        Keys.onShortcutOverride: (event) => {
            if (root.selectionManager && (event.matches(StandardKey.Copy) || event.matches(StandardKey.SelectAll))) event.accepted = true
        }
        Keys.onPressed: (event) => {
            if (root.selectionManager && event.matches(StandardKey.Copy)) {
                root.selectionManager.copySelection()
                event.accepted = true
                return
            }
            if (root.selectionManager && event.matches(StandardKey.SelectAll)) {
                root.selectionManager.selectLoaded()
                event.accepted = true
                return
            }
            if (root.selectionManager && [Qt.Key_Left, Qt.Key_Right, Qt.Key_Up, Qt.Key_Down, Qt.Key_Home, Qt.Key_End].includes(event.key))
                Qt.callLater(root.syncKeyboardSelection)
        }
        HoverHandler { cursorShape: root.hoverCursor(point.position.x, point.position.y) }
        PointHandler {
            id: pressTracker
            acceptedButtons: Qt.LeftButton
            enabled: !root.selectionManager
            target: null
            onActiveChanged: if (active) {
                editor.forceActiveFocus()
                SelectionCoordinator.activate(root)
                if (root.selectionView) root.selectionView.cancelFlick()
                // 等原生按下事件落定后读取锚点；观察器只被动跟踪，不抢走选区手势。
                Qt.callLater(() => {
                    if (pressTracker.active) root.dragAnchor = editor.cursorPosition === editor.selectionStart ? editor.selectionEnd : editor.selectionStart
                })
            }
        }
        TapHandler {
            enabled: !root.selectionManager
            acceptedButtons: Qt.LeftButton
            gesturePolicy: TapHandler.DragThreshold
            onDoubleTapped: (point) => {
                let position = editor.positionAt(point.position.x, point.position.y)
                const rect = editor.positionToRectangle(position)
                if (position > 0 && rect.x > point.position.x && Math.abs(rect.y - point.position.y) < rect.height) --position
                const range = TextSelectionRules.range(root.selectionText, position, 1)
                // 原生选择完成后补充共享的中文分词规则，避免与左键拖动竞争。
                Qt.callLater(() => editor.select(range.start, range.end))
            }
        }
    }
    Design.ChatSelectionPart {
        id: selectionPart
        manager: root.selectionManager
        target: editor
        messageId: root.messageId
        blockIndex: root.blockIndex
        textLength: editor.length
        positionFor: (x, y) => editor.positionAt(x, y)
        rangeFor: (position, unit) => TextSelectionRules.range(root.selectionText, position, unit)
        projectRange: (start, end) => {
            root.projectingSelection = true
            try {
                editor.select(start, end)
                if (root.selectionManager && root.selectingCells)
                    root.selectionManager.document.setTableRows(root.messageId, root.blockIndex, root.cells.rows)
            }
            finally { root.projectingSelection = false }
        }
    }
    Design.SelectionSurface {
        anchors.fill: parent
        z: 2
        visible: root.selectionManager !== null
        documentPart: selectionPart
        positionFor: (x, y, nearest) => {
            let position = editor.positionAt(x, y)
            if (!nearest) {
                const rect = editor.positionToRectangle(position)
                if (position > 0 && rect.x > x && Math.abs(rect.y - y) < rect.height) --position
            }
            return position
        }
        rangeFor: (position, unit) => TextSelectionRules.range(root.selectionText, position, unit)
        applySelection: (start, end) => editor.select(start, end)
        cursorFor: (x, y) => root.hoverCursor(x, y)
        onFocusRequested: editor.forceActiveFocus()
        onContextRequested: (x, y) => textMenu.popup(root, x, y)
        onTapped: (x, y) => { const link = editor.linkAt(x, y); if (link) root.linkActivated(link); else root.tapped() }
    }
    MouseArea {
        visible: !root.selectionManager
        anchors.fill: parent
        z: 1
        acceptedButtons: Qt.RightButton
        onPressed: (mouse) => { SelectionCoordinator.activate(root); textMenu.popup(root, mouse.x, mouse.y) }
    }
    Design.SelectionAutoScroll {
        selectionItem: editor
        view: root.selectionManager ? null : root.selectionView
        scenePointer: pressTracker.point.scenePosition
        dragging: pressTracker.active && Math.abs(pressTracker.point.scenePosition.x - pressTracker.point.scenePressPosition.x)
                  + Math.abs(pressTracker.point.scenePosition.y - pressTracker.point.scenePressPosition.y) > TextSelectionRules.dragDistance
        onExtendRequested: (x, y) => editor.select(root.dragAnchor, editor.positionAt(x, y))
    }
    Design.ContextMenu {
        id: textMenu
        Design.ContextMenuItem { text: "复制"; iconName: "copy"; shortcutLabel: Qt.platform.os === "osx" ? "⌘C" : ""; enabled: root.selectionManager ? root.selectionManager.document.selectionLength > 0 : editor.selectionStart !== editor.selectionEnd; onTriggered: { if (root.selectionManager) root.selectionManager.copySelection(); else { SelectionCoordinator.activate(root); SelectionCoordinator.copy() } } }
        Design.ContextMenuItem { visible: root.selectionManager !== null; text: "全选已加载聊天"; iconName: "select"; shortcutLabel: Qt.platform.os === "osx" ? "⌘A" : ""; onTriggered: root.selectionManager.selectLoaded() }
        Design.ContextMenuItem { text: "全选当前段落"; iconName: "select"; onTriggered: { editor.forceActiveFocus(); if (root.selectionManager) { SelectionCoordinator.activate(root.selectionManager.document); root.selectionManager.document.select(root.messageId, root.blockIndex, 0, root.messageId, root.blockIndex, editor.length) } else editor.selectAll() } }
    }
}
