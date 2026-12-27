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
    readonly property int proseSize: large ? Design.Theme.readingSize : Design.Theme.bodySize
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

    // 只展示当前章节，完整标题列表按需展开。原目录锚点和阅读位置仍由正文维护。
    readonly property int chapterIndex: entries.length ? Math.max(0, Math.min(selected, entries.length - 1)) : -1
    function jump(index) {
        if (index >= 0 && index < entries.length) headingRequested(entries[index])
    }
    Design.IconButton {
        visible: strip.entries.length > 1 && strip.width >= 410
        enabled: strip.chapterIndex > 0
        rotation: 180
        implicitWidth: 24
        iconName: "right"
        tooltip: Design.UiText.get("上一章")
        onClicked: strip.jump(strip.chapterIndex - 1)
    }
    Design.DialogSelect {
        id: chapters
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.maximumWidth: 360
        Layout.preferredHeight: Design.Theme.dialogButtonHeight
        visible: count > 0
        model: strip.entries.map((entry, i) => String(i + 1).padStart(2, "0") + "    " + entry.title)
        currentIndex: strip.chapterIndex
        onModelChanged: Qt.callLater(() => { currentIndex = Qt.binding(() => strip.chapterIndex) })
        onActivated: index => {
            strip.jump(index)
            currentIndex = Qt.binding(() => strip.chapterIndex)
        }
        font.pixelSize: Design.Theme.bodySize
        font.family: Design.Theme.font
        captionColor: Design.Theme.text
        leftPadding: 8
        popupWidth: Math.max(width, Math.min(360, strip.width - 40))
        background: Rectangle {
            radius: 7
            color: chapters.hovered || chapters.down ? Design.Theme.hover : "transparent"
            border.color: chapters.visualFocus ? Design.Theme.accent : "transparent"
        }
    }
    Design.IconButton {
        visible: strip.entries.length > 1 && strip.width >= 410
        enabled: strip.chapterIndex + 1 < strip.entries.length
        implicitWidth: 24
        iconName: "right"
        tooltip: Design.UiText.get("下一章")
        onClicked: strip.jump(strip.chapterIndex + 1)
    }
    Design.InterfaceLabel {
        visible: !chapters.count
        Layout.minimumWidth: 0
        text: Design.UiText.get("正文")
        font.pixelSize: Design.Theme.bodySize
        color: Design.Theme.secondary
        elide: Text.ElideRight
    }
    Item { Layout.fillWidth: true; Layout.preferredWidth: 0; Layout.minimumWidth: 0 }
    Rectangle {
        visible: strip.width >= 540 && strip.range > 0
        Layout.preferredWidth: 64
        implicitHeight: 3
        radius: 1.5
        color: Design.Theme.border
        Rectangle {
            width: parent.width * strip.percent / 100
            height: parent.height; radius: parent.radius
            color: Design.Theme.accent
        }
    }
    Design.InterfaceLabel {
        visible: strip.width >= 342
        color: Design.Theme.secondary
        text: strip.percent + "%"
        font.pixelSize: Design.Theme.captionSize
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
