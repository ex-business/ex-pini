pragma ComponentBehavior: Bound
import QtQuick
import "BlockGeometry.js" as Geometry
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import ExAgent.Chat

Rectangle {
    id: root
    HoverHandler { id: codeHover; blocking: false }
    required property string code
    readonly property Item windowAction: windowButton.visible ? windowButton : null
    property Component headerContent: null
    property var sourceBlock: null
    property bool detached: false
    property bool windowAllowed: true
    property string filePath: ""
    property var fileWorkspace: null
    readonly property var fileSource: fileWorkspace && "threadSource" in fileWorkspace ? fileWorkspace.threadSource : null
    property string threadArtifact: fileSource?.threadArtifact || ""
    property string threadSession: fileSource?.threadSession || ""
    property int initialPage: 0
    function openInWindow() {
        // 历史消息和文件预览可能没有块 ID；按会话、消息或文件位置生成稳定标识，重复打开唤回原窗口。
        // 同名文件可分别由多个任务交付，不共用窗口或借用当前会话。
        if (!windowAllowed || (fileSource && !threadArtifact)) return
        const identity = threadArtifact
            ? JSON.stringify([threadArtifact, threadSession, fileSource?.directory, fileSource?.file,
                              filePath || messageId, blockIndex, Qt.md5(code)])
            : JSON.stringify([controller.currentWorkspaceId, filePath ? "" : (threadSession || controller.currentSessionId),
                              filePath || messageId, blockIndex])
        const block = Object.assign({ rendererKind: 2, text: code, language: language, shell: shell, command: command }, sourceBlock || {})
        block.blockId = block.blockId || ("code-" + Qt.md5(identity))
        block.title = block.shell ? "Shell" : filePath ? filePath.split("/").pop() : (block.title || languageTitle)
        block.initialPage = initialPage
        // 无存储块的历史消息也要保留真实来源。工作区、远程命令和普通文件不继承聊天授权。
        if (threadArtifact) block.threadArtifact = threadArtifact
        if (threadSession && !controller.previewMode) block.threadSession = threadSession
        controller.blockViews.detach(block)
    }
    property bool shellOutput: shell
    property bool shell: false
    property string command: ""
    property int commandStatus: 0
    property string language: ""
    readonly property string languageTitle: {
        switch (language.toLowerCase()) {
        case "bash": return "Bash"
        case "shell": case "sh": return "Shell"
        case "zsh": return "Zsh"
        case "ps1": case "pwsh": case "powershell": return "PowerShell"
        case "py": case "python": return "Python"
        case "js": case "javascript": return "JavaScript"
        case "ts": case "typescript": return "TypeScript"
        case "golang": case "go": return "Go"
        case "c": return "C"
        case "cpp": case "c++": case "cxx": return "C++"
        case "": case "text": return "纯文本"
        default: return language
        }
    }
    required property QtObject controller
    property var outerWheel: null
    property string messageId: ""
    property int blockIndex: 0
    readonly property var selectionManager: outerWheel ? outerWheel.selectionManager : null
    // 独立窗口扣除外边距、块菜单、代码头尾，剩余高度供虚拟行列表滚动。
    property int maximumCodeHeight: detached && Window.window
        ? Math.max(lineHeight, Window.window.height - 32 - 35 - codeHeader.height)
        : Geometry.inlineCodeLimit
    // 工作区源码联动只调用此适配层，聊天代码块的虚拟行与滚动机制保持原样。
    signal sourceViewportChanged()
    function sourceRowAt(y) { return Math.max(0,Math.min(lines.lineCount-1,Math.floor((y-codeHeader.height+codeView.contentY)/lineHeight))) }
    function sourceRowY(row) {
        const y=row*lineHeight
        if(y<codeView.contentY || y>codeView.contentY+codeView.height-lineHeight)codeView.contentY=Math.max(0,Math.min(codeView.contentHeight-codeView.height,y))
        return codeHeader.height+y-codeView.contentY
    }
    Connections { target: codeView; function onContentYChanged() { root.sourceViewportChanged() } }
    property int knownLineCount: -1
    readonly property int layoutLineCount: knownLineCount >= 0 ? knownLineCount : lines.lineCount
    // 文字、测量、命中与选择区域共享字号和行高，保持13px默认几何。
    readonly property int codeFontSize: { const revision=ChatConfiguration.revision; return ChatConfiguration.snapshot("").effective.codeFontSize || 13 }
    readonly property int lineHeight: Geometry.codeLineHeightFor(codeFontSize)
    readonly property int viewportHeight: Geometry.codeViewport(layoutLineCount,maximumCodeHeight,codeFontSize)
    readonly property int firstVisibleLine: Math.max(1, Math.floor(codeView.contentY / lineHeight) + 1)
    readonly property int lastVisibleLine: Math.min(lines.lineCount, Math.ceil((codeView.contentY + codeView.height) / lineHeight))
    implicitHeight: codeHeader.height + viewportHeight
    radius: Design.Theme.controlRadius
    color: shell ? Design.Theme.tokens.shellSurface : Design.Theme.code
    border.color: shell ? Design.Theme.tokens.shellBorder : Design.Theme.border
    clip: true
    activeFocusOnTab: true
    function selectCode() {
        if (selectionManager) {
            SelectionCoordinator.activate(selectionManager.document)
            selectionManager.document.select(messageId, blockIndex, 0, messageId, blockIndex, code.length)
        } else lines.selectAll()
    }
    function clearSelection() { lines.select(lines.selectionCursor, lines.selectionCursor) }
    readonly property int selectionLength: lines.selectionLength
    function selectedContent() { return lines.selectedText }
    readonly property var caret: {
        return lines.selectionCursor >= 0 ? lines.cursorGeometry(metrics.font) : ({row: 0, x: 0})
    }
    function revealCursor() {
        const y = caret.row * lineHeight
        if (y < codeView.contentY + 12) codeView.contentY = y - 12
        else if (y + lineHeight > codeView.contentY + codeView.height - 12) codeView.contentY = y + lineHeight - codeView.height + 12
        const x = caret.x + 15
        if (x < codeView.contentX + 15) codeView.contentX = Math.max(0, x - 15)
        else if (x > codeView.contentX + codeView.width - 20) codeView.contentX = x - codeView.width + 20
    }
    onActiveFocusChanged: if (activeFocus && !selectionManager) SelectionCoordinator.activate(root)
    onSelectionLengthChanged: if (!selectionManager) SelectionCoordinator.changed(root)
    function copySelection() { if (lines.selectionLength > 0) { controller.copyText(lines.selectedText); copyTimer.restart() } }
    Shortcut { sequence: StandardKey.SelectAll; enabled: root.activeFocus; onActivated: root.selectCode() }
    Keys.onShortcutOverride: (event) => { if (root.selectionManager && event.matches(StandardKey.Copy)) event.accepted = true }
    Keys.onPressed: (event) => {
        if (root.selectionManager && event.matches(StandardKey.Copy)) {
            root.selectionManager.copySelection(); event.accepted = true; return
        }
        if (![Qt.Key_Left, Qt.Key_Right, Qt.Key_Up, Qt.Key_Down, Qt.Key_Home, Qt.Key_End].includes(event.key)) return
        let key = event.key
        const command = Qt.platform.os === "osx" && (event.modifiers & Qt.ControlModifier)
        if (command && key === Qt.Key_Left) key = Qt.Key_Home
        if (command && key === Qt.Key_Right) key = Qt.Key_End
        lines.moveCursor(key, (event.modifiers & Qt.ShiftModifier) !== 0,
                         (event.modifiers & (Qt.platform.os === "osx" ? Qt.AltModifier : Qt.ControlModifier)) !== 0, metrics.font)
        if (root.selectionManager) {
            SelectionCoordinator.activate(root.selectionManager.document)
            root.selectionManager.document.select(root.messageId, root.blockIndex, lines.selectionAnchor,
                                                   root.messageId, root.blockIndex, lines.selectionCursor)
        }
        revealCursor()
        event.accepted = true
    }
    Accessible.role: Accessible.Pane
    Accessible.name: (language || "文本") + " 代码块，" + lines.lineCount + " 行"
    Accessible.description: "已格式化 " + lines.formattedLineCount + " 行，当前缓存 " + lines.cachedLineCount + " 行"

    CodeLineModel {
        id: lines
        language: root.shellOutput ? (/\b(?:rg|sed|nl|cat|head|tail)\b/.test(root.command) && /\.go\b/.test(root.command)
                                ? "go-read-output" : "terminal-output") : root.language
        code: root.code
        dark: Design.Theme.dark
        syntaxPalette: Design.Theme.syntaxPalette
        onPreparingChanged: {
            if (root.selectionManager) {
                root.selectionManager.layoutChangeStarting()
                Qt.callLater(root.selectionManager.layoutChangeFinished)
            }
        }
    }
    Text {
        visible: lines.preparing && lines.lineCount === 0
        x: 15; y: 46
        text: "正在准备代码…"
        color: Design.Theme.muted
        font.pixelSize: Design.Theme.captionSize
    }
    Design.ChatSelectionPart {
        id: selectionPart
        manager: root.selectionManager
        target: selectionMouse
        scrollView: codeView
        messageId: root.messageId
        blockIndex: root.blockIndex
        textLength: root.code.length
        positionFor: (x, y) => selectionMouse.hitPosition(x, y, true)
        rangeFor: (position, unit) => lines.rangeAt(position, unit)
        projectRange: (start, end) => lines.select(start, end)
    }
    FontMetrics { id: metrics; font.family: Design.Theme.monoFont; font.pixelSize: root.codeFontSize }
    Item {
        id: codeHeader
        width: parent.width
        height: root.shell ? shellHeading.implicitHeight + 14 : Geometry.codeHeaderHeight
        Loader { anchors.fill: parent; anchors.rightMargin: windowButton.visible ? 32 : 0; sourceComponent: root.headerContent }
        Column {
            id: shellHeading
            visible: root.shell
            x: 10; y: 6; width: parent.width - 20 - (windowButton.visible ? 28 : 0); spacing: 8
            Text { text: root.command ? "Shell" : "输出"; color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize }
            Text {
                width: parent.width
                visible: root.command.length > 0
                // 长命令按需展开原文，常规浏览只占两行。
                property bool fullCommand: false
                Connections {
                    target: root
                    function onCommandChanged() { shellCommandText.fullCommand = false }
                }
                id: shellCommandText
                text: root.shell ? "$ " + MarkdownFormatter.shellPreview(fullCommand ? root.command : root.command.slice(0, 1024), Design.Theme.dark) : ""
                textFormat: Text.StyledText
                font.family: Design.Theme.monoFont; font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
                maximumLineCount: fullCommand ? 2147483647 : 2
                wrapMode: Text.Wrap
                elide: fullCommand ? Text.ElideNone : Text.ElideRight
                TapHandler {
                    enabled: shellCommandText.fullCommand || shellCommandText.truncated || root.command.length > 1024
                    cursorShape: Qt.PointingHandCursor
                    onTapped: shellCommandText.fullCommand = !shellCommandText.fullCommand
                }
            }
        }
        RowLayout {
            visible: !root.shell && !root.headerContent
            anchors.fill: parent
            anchors.leftMargin: 15
            anchors.rightMargin: windowButton.visible ? 40 : 8
            spacing: 6
            Design.Icon { name: "code"; implicitWidth: 15; implicitHeight: 15 }
            Text { text: root.languageTitle; color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize }
            Item { Layout.fillWidth: true }
            Text { visible: lines.selectionLength > 0 || copyTimer.running; text: lines.selectionLength > 0 ? "已选 " + lines.selectionLength + " 字符" : "已复制"; color: Design.Theme.secondary; font.pixelSize: Design.Theme.compactSize }
            Design.IconButton {
                iconName: "select"
                tooltip: "全选代码"
                onClicked: { root.forceActiveFocus(); root.selectCode() }
            }
            Design.IconButton {
                visible: lines.selectionLength > 0
                iconName: "copy"
                tooltip: "复制所选代码"
                onClicked: root.copySelection()
            }
            Design.IconButton {
                focusPolicy: Qt.StrongFocus
                readonly property bool revealed: codeHover.hovered || activeFocus || copyTimer.running
                Layout.preferredWidth: root.width < 352 && !revealed ? 0 : implicitWidth
                opacity: revealed ? 1 : 0
                iconName: copyTimer.running ? "check" : "copy"
                tooltip: "复制完整代码"
                onClicked: { root.controller.copyText(root.code); copyTimer.restart() }
            }
        }
        Design.IconButton {
            id: windowButton
            anchors.top: parent.top; anchors.right: parent.right
            anchors.topMargin: 2; anchors.rightMargin: 6
            focusPolicy: Qt.StrongFocus
            visible: !root.detached && root.windowAllowed
            implicitWidth: 32; implicitHeight: 32
            iconName: "expand"; tooltip: "在独立窗口打开"
            onClicked: root.openInWindow()
        }
    }
    ListView {
        id: codeView
        objectName: "virtualCodeLines"
        property bool pixelWheelEnabled: true
        property bool pixelWheelAnimated: Design.Theme.motionEnabled
        readonly property bool pixelWheelMoving: codeVerticalWheel.kineticRunning || codeHorizontalWheel.kineticRunning
        function pixelScrollBy(x: real, y: real): point { return Qt.point(codeHorizontalWheel.consumePixels(x), codeVerticalWheel.consumePixels(y)) }
        signal pixelScrollStarted()
        onContentYChanged: if (movingVertically || codeVerticalWheel.animating || verticalBar.pressed) rangeIdle.restart()
        anchors.top: codeHeader.bottom
        width: parent.width
        height: root.viewportHeight
        model: lines
        clip: true
        pixelAligned: true
        reuseItems: true
        // 内容切换会先清空行索引，避免上一块异步创建的行在新模型上越界取消。
        cacheBuffer: 0
        displayMarginBeginning: root.lineHeight
        displayMarginEnd: root.lineHeight
        topMargin: 12
        bottomMargin: 12
        boundsBehavior: Flickable.StopAtBounds
        acceptedButtons: Qt.NoButton
        flickableDirection: Flickable.AutoFlickIfNeeded
        contentWidth: Math.max(width, lines.maximumColumns * metrics.averageCharacterWidth + 34)
        ScrollBar.vertical: ScrollBar { id: verticalBar; policy: ScrollBar.AsNeeded; width: 6; z: 3 }
        ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded; height: 6; z: 3 }
        Design.SmoothWheel { id: codeVerticalWheel; linkedWheel: codeHorizontalWheel; view: codeView; stepSize: root.lineHeight * 3; outerWheel: root.outerWheel }
        Design.SmoothWheel { id: codeHorizontalWheel; view: codeView; orientation: Qt.Horizontal; stepSize: 66 }
        Design.SelectionSurface {
            id: selectionMouse
            parent: codeView
            anchors.fill: parent
            z: 2
            Accessible.role: Accessible.EditableText
            Accessible.name: "代码选择区域"
            Accessible.focusable: true
            Accessible.description: "已选择 " + lines.selectionLength + " 个字符；支持跨行选择、全选与复制"
            documentPart: selectionPart
            selectionAnchor: lines.selectionAnchor
            // 视口仍可完整拖选，光标仅在有效行的文本范围内显示I形。
            cursorFor: (x, y) => {
                const p = codeView.mapToItem(codeView.contentItem, x, y)
                const row = Math.floor(p.y / root.lineHeight)
                return lines.textAtPixel(row, p.x - 15, metrics.font) ? Qt.IBeamCursor : Qt.ArrowCursor
            }
            function hitPosition(x, y, nearestCursor) {
                const p = codeView.mapToItem(codeView.contentItem, x, Math.max(0, Math.min(codeView.height - 1, y)))
                const rowIndex = Math.max(0, Math.min(lines.lineCount - 1, Math.floor(p.y / root.lineHeight)))
                return lines.positionAtPixel(rowIndex, Math.max(0, p.x - 15), metrics.font, nearestCursor)
            }
            positionFor: (x, y, nearest) => hitPosition(x, y, nearest)
            rangeFor: (position, unit) => lines.rangeAt(position, unit)
            applySelection: (start, end) => { if (!root.selectionManager) SelectionCoordinator.activate(root); lines.select(start, end) }
            onFocusRequested: { codeView.cancelFlick(); if (!root.selectionManager) SelectionCoordinator.activate(root); root.forceActiveFocus() }
            onContextRequested: (x, y) => codeMenu.popup(selectionMouse, x, y)
        }
        Design.SelectionAutoScroll {
            selectionItem: selectionMouse
            view: root.selectionManager && (selectionMouse.scenePointer.y < selectionMouse.mapToItem(null, 0, -24).y
                  || selectionMouse.scenePointer.y > selectionMouse.mapToItem(null, 0, selectionMouse.height + 24).y) ? null : codeView
            horizontal: true
            scenePointer: selectionMouse.scenePointer
            dragging: selectionMouse.selectingDrag && (selectionMouse.pressedButtons & Qt.LeftButton) !== 0
            onExtendRequested: (x, y) => selectionMouse.extend(x, y)
        }
        // 只读代码仅展示选区，不绘制编辑器式插入竖线；键盘定位仍用于扩选和滚动。
        // 每行都是固定高度的可回收 delegate，超出视口的行不创建富文本对象。
        component CodeRow: Item {
            id: row
            required property string highlightedLine
            required property string plainLine
            required property int lineNumber
            required property int selectionFrom
            required property int selectionTo
            readonly property string displayLine: plainLine.slice(0, 24 * 1024).replace(/\t/g, "    ")
            width: codeView.contentWidth
            height: root.lineHeight
            Rectangle {
                // 选区是轻量背景，代码行不再为选择功能创建完整 QTextDocument。
                x: 15 + metrics.advanceWidth(row.displayLine.slice(0, row.selectionFrom))
                width: metrics.advanceWidth(row.displayLine.slice(row.selectionFrom, row.selectionTo))
                height: root.lineHeight
                visible: row.selectionTo > row.selectionFrom
                color: Design.Theme.tokens.selection
            }
            Text {
                x: 15
                width: parent.width - 30
                height: parent.height
                text: row.highlightedLine
                textFormat: Text.StyledText
                wrapMode: Text.NoWrap
                verticalAlignment: Text.AlignVCenter
                color: Design.Theme.text
                font.family: Design.Theme.monoFont
                font.pixelSize: root.codeFontSize
                Accessible.role: Accessible.StaticText
                Accessible.name: "第 " + row.lineNumber + " 行：" + row.plainLine
            }
        }
        delegate: CodeRow {}
    }
    // 行号提示浮在视口上，出现和消失不会改变块高度或聊天的阅读位置。
    Rectangle {
        objectName: "visibleLineRange"
        visible: rangeIdle.running && lines.lineCount * root.lineHeight > codeView.height
        anchors.right: codeView.right
        anchors.bottom: codeView.bottom
        anchors.margins: 8
        width: rangeLabel.implicitWidth + 12
        height: rangeLabel.implicitHeight + 6
        radius: 5
        color: Design.Theme.surface
        border.color: Design.Theme.border
        Text {
            id: rangeLabel
            anchors.centerIn: parent
            text: parent.visible ? root.firstVisibleLine + "–" + root.lastVisibleLine + " / " + lines.lineCount + " 行" : ""
            color: Design.Theme.secondary
            font.pixelSize: Design.Theme.compactSize
        }
    }
    Timer { id: rangeIdle; interval: 160 }
    Timer { id: copyTimer; interval: 1800 }
    Design.ContextMenu {
        id: codeMenu
        Design.ContextMenuItem { text: "复制所选聊天内容"; iconName: "copy"; shortcutLabel: Qt.platform.os === "osx" ? "⌘C" : ""; visible: root.selectionManager !== null; enabled: root.selectionManager && root.selectionManager.document.selectionLength > 0; onTriggered: root.selectionManager.copySelection() }
        Design.ContextMenuItem { text: "复制所选代码"; iconName: "copy"; enabled: lines.selectionLength > 0; onTriggered: root.copySelection() }
        Design.ContextMenuItem { text: "全选代码"; iconName: "select"; shortcutLabel: Qt.platform.os === "osx" ? "⌘A" : ""; onTriggered: { root.forceActiveFocus(); root.selectCode() } }
        Design.ContextMenuItem { text: "复制完整代码"; iconName: "copy"; onTriggered: root.controller.copyText(root.code) }
    }
}
