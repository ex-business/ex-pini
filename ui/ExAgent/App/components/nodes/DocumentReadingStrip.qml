pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "DocumentReadingMemory.js" as Memory

// 目录与正文共用原有 Markdown 锚点。阅读状态按来源及不可变版本隔离，切换文件不复用正文。
RowLayout {
    id: strip
    required property Flickable viewport
    required property string identity
    required property var results
    // 需求的分节标题独立于正文，跳转到标题本身就应更新当前章节。
    property var sectionStarts: results
    required property var entries
    property bool navigating: false
    signal headingRequested(var entry)
    readonly property bool ready: visible && !!viewport && viewport.height > 0
        && !!results && results.length > 0 && results.every(item => !!item && item.layoutReady)
    readonly property int proseSize: large ? 19 : 16
    readonly property real range: viewport ? Math.max(0, viewport.contentHeight - viewport.height) : 0
    readonly property int percent: range ? Math.round(100 * Math.min(1, Math.max(0, viewport.contentY / range))) : 0
    property bool large: false
    property var bookmark: null
    property var pending: null
    property bool initialized: false
    property int selected: -1
    property bool atBookmark: false
    spacing: 6
    Layout.minimumWidth: 0
    Layout.fillWidth: true

    function snapshot() {
        const top = viewport.contentY
        const surface = viewport.contentItem
        let index = results.length - 1
        while (index > 0 && sectionStarts[index].mapToItem(surface, 0, 0).y > top + 1) --index
        const part = results[index]
        const point = part.readingPoint(surface, top)
        return { section: index, point: point, top: top }
    }
    function yFor(mark) {
        if (!mark.point || mark.top <= 0) return mark.top
        return results[mark.section]?.readingY(viewport.contentItem, mark.point) ?? mark.top
    }
    function remember() {
        if (!ready || pending || navigating || !initialized) return
        const mark = snapshot()
        Memory.save(identity, mark, bookmark, large)
        atBookmark = !!bookmark && Math.abs(viewport.contentY - Math.min(range, yFor(bookmark))) < 2
        const name = mark.point ? results[mark.section].currentHeading(mark.point) : null
        // 短尾章滚到底也无法贴齐视口顶部。到达真实文末时选中末章，书签仍按首行字形恢复。
        const atEnd = range > 1 && viewport.contentY >= range - 1
        selected = atEnd ? entries.length - 1 :
            entries.findIndex(entry => (entry.section || 0) === mark.section && entry.name === name)
        if (selected >= 0) chapters.positionViewAtIndex(selected, ListView.Contain)
    }
    function reset() {
        if (!initialized) return
        const saved = Memory.get(identity)
        bookmark = saved?.bookmark || null
        large = !!saved?.large
        selected = -1
        atBookmark = false
        restore(saved?.position || {top: 0})
    }
    function restore(mark) {
        pending = mark
        if (ready) settle.restart()
    }
    function interrupt() {
        pending = null
        settle.stop()
    }
    function changeSize() {
        if (!ready) return
        const mark = snapshot()
        large = !large
        restore(mark)
    }
    function markOrReturn() {
        if (!ready) return
        // 滚动采样尚未到下一帧时，仍以点击当下的位置决定是返回还是移除。
        if (bookmark && Math.abs(viewport.contentY - Math.min(range, yFor(bookmark))) >= 2) {
            restore(bookmark)
            return
        }
        bookmark = bookmark ? null : snapshot()
        remember()
    }
    Component.onCompleted: { initialized = true; reset() }
    onIdentityChanged: reset()
    onNavigatingChanged: {
        if (navigating) interrupt()
        else capture.restart()
    }
    onReadyChanged: {
        if (!initialized) return
        if (!ready) {
            settle.stop()
            capture.stop()
        } else if (!navigating) restore(pending || Memory.get(identity)?.position || {top: 0})
    }
    onEntriesChanged: if (initialized && ready) capture.restart()

    Connections {
        target: strip.viewport
        function onMovementStarted() { strip.interrupt() }
        function onMovementEnded() { strip.remember() }
        function onContentYChanged() {
            if (!strip.ready || strip.pending) return
            if (strip.atBookmark && strip.bookmark && Math.abs(strip.viewport.contentY -
                Math.min(strip.range, strip.yFor(strip.bookmark))) >= 2) strip.atBookmark = false
            if (!capture.running) capture.start()
        }
    }
    // 变宽与字号切换后等待本轮布局发布。用户主动滚动、目录跳转优先。
    Timer {
        id: settle
        interval: 24
        onTriggered: {
            if (!strip.ready || !strip.pending || strip.navigating) return
            for (const result of strip.results) result.ensurePolished()
            const y = strip.yFor(strip.pending)
            strip.viewport.contentY = Math.max(0, Math.min(strip.range, y))
            strip.pending = null
            strip.remember()
        }
    }
    Timer { id: capture; interval: 72; onTriggered: strip.remember() }

    // 一次展示整数个章节。过长标题在自己的格内省略，不在视口边缘截掉相邻章节。
    readonly property bool overflow: entries.length > Math.max(1, Math.floor((width - 194) / 124))
    Design.IconButton {
        visible: strip.overflow
        enabled: !chapters.atXBeginning
        rotation: 180
        implicitWidth: 24
        iconName: "right"
        tooltip: Design.UiText.get("上一组章节")
        onClicked: chapters.shiftPage(-1)
    }
    ListView {
        id: chapters
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.preferredHeight: Design.Theme.dialogButtonHeight
        orientation: ListView.Horizontal
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        model: strip.entries
        spacing: 4
        reuseItems: true
        snapMode: ListView.SnapToItem
        readonly property int capacity: Math.max(1, Math.min(count, Math.floor((width + spacing) / 124)))
        readonly property real cellWidth: Math.max(1, (width + spacing) / capacity - spacing)
        function shiftPage(by) {
            const first = Math.round((contentX - originX) / (cellWidth + spacing))
            positionViewAtIndex(Math.max(0, Math.min(count - capacity, first + by * capacity)), ListView.Beginning)
        }
        function alignCurrent() {
            if (count && width > 0) {
                forceLayout()
                positionViewAtIndex(Math.min(Math.max(strip.selected, 0), Math.max(0, count - capacity)), ListView.Beginning)
            }
        }
        onWidthChanged: Qt.callLater(alignCurrent)
        onCountChanged: Qt.callLater(alignCurrent)
        WheelHandler {
            // 鼠标竖向滚轮只在目录实际溢出时平移，触控板仍沿用 ListView 的横向滚动。
            target: null
            acceptedDevices: PointerDevice.Mouse
            enabled: chapters.contentWidth > chapters.width
            onWheel: event => {
                const shift = event.pixelDelta.y || event.angleDelta.y
                if (shift) chapters.shiftPage(shift < 0 ? 1 : -1)
            }
        }
        delegate: Button {
            id: tab
            required property int index
            required property var modelData
            readonly property bool chosen: strip.selected === index
            width: chapters.cellWidth
            height: chapters.height
            text: modelData.title
            Accessible.name: text
            Accessible.selected: chosen
            enabled: strip.ready
            ToolTip.visible: hovered && label.truncated
            ToolTip.text: text.replace(/&/g,"&amp;").replace(/</g,"&lt;")
            onClicked: strip.headingRequested(modelData)
            background: Rectangle {
                radius: Design.Theme.controlRadius
                color: tab.hovered ? Design.Theme.hover : "transparent"
                border.color: tab.visualFocus ? Design.Theme.accent : "transparent"
                Rectangle {
                    anchors.bottom: parent.bottom
                    height: 2; width: parent.width
                    visible: tab.chosen
                    color: Design.Theme.accent
                }
            }
            contentItem: Design.InterfaceLabel {
                id: label
                font.pixelSize: 13
                font.weight: tab.chosen ? Font.DemiBold : Font.Normal
                textFormat: Text.PlainText
                text: String(tab.index + 1).padStart(2, "0") + "  " + tab.text
                color: tab.chosen ? Design.Theme.accent : Design.Theme.secondary
                elide: Text.ElideRight
            }
        }
        Design.InterfaceLabel {
            anchors.fill: parent
            visible: !chapters.count
            text: Design.UiText.get("正文")
            color: Design.Theme.secondary
        }
    }
    Design.IconButton {
        visible: strip.overflow
        enabled: !chapters.atXEnd
        implicitWidth: 24
        iconName: "right"
        tooltip: Design.UiText.get("下一组章节")
        onClicked: chapters.shiftPage(1)
    }
    Design.InterfaceLabel {
        visible: strip.width >= 342
        color: Design.Theme.secondary
        text: strip.percent + "%"
        font.pixelSize: 12
        Layout.preferredWidth: 40
        horizontalAlignment: Text.AlignRight
        Accessible.name: Design.UiText.get("阅读位置") + " " + text
    }
    Design.DialogAction {
        quiet: true
        text: strip.large ? "A−" : "A+"
        enabled: strip.ready
        Accessible.name: Design.UiText.get(strip.large ? "恢复字号" : "放大正文")
        onClicked: strip.changeSize()
    }
    Design.DialogAction {
        enabled: strip.ready && !!strip.identity
        quiet: !strip.bookmark
        text: Design.UiText.get(!strip.bookmark ? "书签" : strip.atBookmark ? "移除书签" : "回到书签")
        onClicked: strip.markOrReturn()
    }
}
