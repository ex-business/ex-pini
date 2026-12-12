pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 在会话层合并刷新，避免每条消息各自加载历史。阅读器不依赖会被回收的消息行。
Item {
    id: links
    required property var controller
    property var index: ({})
    property var opened: null
    signal returned(string message)
    property string session: ""
    property int revision: -1
    property bool monitorAccess: false
    readonly property Design.TaskDeliverableReader reader: viewer.item as Design.TaskDeliverableReader
    function messageForTask(task) {
        refresh()
        return Object.keys(index).find(id => index[id].task === task) || ""
    }
    function matches(entry) {
        const current = index[entry.message]
        return !!current && current.session === entry.session && current.member === entry.member
            && current.task === entry.task && current.run === entry.run && current.digest === entry.digest
    }
    function refresh() {
        if (session !== controller.currentSessionId) monitorAccess = false
        session = controller.currentSessionId
        const next = visible && !controller.previewMode ? controller.teamRuntime?.taskMessageIndex() || ({}) : ({})
        if (JSON.stringify(index) !== JSON.stringify(next)) index = next
        const first = Object.keys(next)[0]
        revision = first ? next[first].directoryRevision : -1
        // 失权后仍需在当前会话发现权限恢复，普通聊天不启动探测。
        if (first) monitorAccess = true
        if (opened && (!matches(opened) || (reader && !reader.versionAccessible()))) opened = null
    }
    function show(entry) {
        refresh()
        if (matches(entry)) opened = entry
    }
    Component.onCompleted: Qt.callLater(refresh)
    onVisibleChanged: Qt.callLater(refresh)
    Connections {
        target: links.controller.messages
        function onModelReset() { Qt.callLater(links.refresh) }
        function onRowsInserted() { Qt.callLater(links.refresh) }
        function onRowsRemoved() { Qt.callLater(links.refresh) }
    }
    Connections {
        target: links.controller.teamRuntime
        function onChanged() { Qt.callLater(links.refresh) }
    }
    Connections {
        target: links.controller
        function onTeamRuntimeChanged() { Qt.callLater(links.refresh) }
        function onSessionChanged() {
            if (links.controller.previewMode || links.session !== links.controller.currentSessionId) {
                links.opened = null
                links.index = ({})
            }
            Qt.callLater(links.refresh)
        }
    }
    Timer {
        interval: 2000
        repeat: true
        running: links.visible && links.monitorAccess && !links.controller.previewMode
        // 空闲时只检测权限目录变化，不周期性扫描全部消息或重算成果摘要。
        onTriggered: {
            if (links.revision < 0 || !links.controller.teamRuntime?.taskMessageAccessCurrent(links.revision)) links.refresh()
            else if (links.reader && !links.reader.versionAccessible()) links.opened = null
        }
    }
    Loader {
        id: viewer
        active: !!links.opened
        sourceComponent: Design.TaskDeliverableReader {
            controller: links.controller
            entry: links.opened || ({})
            onClosed: {
                if (links.opened && links.matches(links.opened)) links.returned(links.opened.message)
                links.opened = null
            }
        }
        onLoaded: (item as Design.TaskDeliverableReader).open()
    }
}
