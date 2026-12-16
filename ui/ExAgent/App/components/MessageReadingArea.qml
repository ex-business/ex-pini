pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 由会话持有阅读器，消息行回收、列表重新排版都不改变阅读对象。
Design.ConversationReadingArea {
    id: area
    required property var links
    readonly property var controller: links.controller
    property var opened: null
    property bool restoreMessage: false
    property bool inputReady: true
    signal referenceAdded(string session)
    reading: !!opened

    function closeReader(restore = true) {
        const previous = opened
        if (!previous) return
        viewer.active = false
        opened = null
        // 宽度恢复后再检查卡片是否仍在视口，避免在另一会话定位旧消息。
        if (restore && restoreMessage && previous.message) Qt.callLater(() => {
            if (area.visible && !area.reading && area.links.matches(previous)) area.links.returned(previous.message)
        })
    }
    function current() {
        if (!visible || !opened || controller.previewMode || controller.currentSessionId !== opened.session) return false
        if (!opened.request) return links.matches(opened)
        const source = controller.teamRuntime.participationContext(opened.session)
        return source.id === opened.request && source.task === opened.task && source.reportDigest === opened.digest
            && source.directoryRevision === opened.directoryRevision
    }
    function openDocument(entry) {
        if (!visible) return
        closeReader(false)
        restoreMessage = true
        opened = entry
        if (current()) viewer.active = true
        else closeReader(false)
    }
    onVisibleChanged: if (!visible) closeReader(false)
    Connections {
        target: area.links
        function onUserScrolled() { area.restoreMessage = false }
        function onDocumentRequested(entry) { area.openDocument(entry) }
        function onIndexChanged() { if (area.opened && !area.opened.request && !area.current()) area.closeReader(false) }
    }
    Connections {
        target: area.controller
        function onSessionChanged() {
            if (area.opened && (area.controller.previewMode || area.controller.currentSessionId !== area.opened.session))
                area.closeReader(false)
        }
    }
    Connections {
        target: area.controller.teamRuntime
        function onChanged() { if (area.opened && !area.current()) area.closeReader(false) }
    }
    Timer {
        interval: 2000
        repeat: true
        running: area.reading && area.visible
        onTriggered: area.checkAccess()
    }
    // 从通知返回时立即复核，不能等下一次定时器再隐藏被撤权的内容。
    function checkAccess() {
        if (!opened) return
        const reader = viewer.item as Design.TaskDeliverableReader
        if (!current() || !controller.teamRuntime.taskMessageAccessCurrent(opened.directoryRevision)
                || !reader || !reader.accessCurrent()) closeReader(false)
    }
    reader: Loader {
        id: viewer
        anchors.fill: parent
        active: false
        sourceComponent: Design.TaskDeliverableReader {
            controller: area.controller
            entry: area.opened || ({})
            canResize: area.canResize
            expanded: area.expanded
            inputReady: area.inputReady
            onResizeRequested: area.expanded = !area.expanded
            onCloseRequested: area.closeReader()
            onReferenceRequested: reference => {
                if (!area.inputReady || !area.controller.projects.writable || !area.current()) return
                const session = area.opened.session
                area.controller.draft += (area.controller.draft.length ? "\n\n" : "") + reference
                area.closeReader()
                area.referenceAdded(session)
            }
        }
    }
}
