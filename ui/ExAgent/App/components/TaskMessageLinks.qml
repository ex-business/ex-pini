pragma ComponentBehavior: Bound
import QtQuick

// 在会话层合并刷新，避免每条消息各自加载历史。阅读器不依赖会被回收的消息行。
Item {
    id: links
    required property var controller
    property var index: ({})
    // 每次展开前重新核对会话、运行归属与目录授权。拒绝时模型会同时撤回当前选区。
    function toggleInstruction(row, message, run) {
        if (!visible || !run || session !== controller.currentSessionId) return
        refresh()
        if (index[run]?.session === session && index[run]?.run === run)
            controller.messages.toggleInstruction(row, message)
    }
    signal documentRequested(var entry)
    signal returned(string message)
    signal userScrolled()
    property string session: ""
    property int revision: -1
    property bool monitorAccess: false
    function messageForTask(task) {
        refresh()
        return Object.keys(index).find(id => index[id].task === task) || ""
    }
    function matches(entry) {
        const current = index[entry.message]
        return !!current && current.session === entry.session && current.member === entry.member
            && current.task === entry.task && current.run === entry.run && current.digest === entry.digest
    }
    // 显式定位会同步核验一次成果。只消耗它之前排队的刷新，后续权限变化仍重新读取。
    property bool refreshPending: false
    function scheduleRefresh() {
        refreshPending = true
        Qt.callLater(flushRefresh)
    }
    function flushRefresh() {
        if (refreshPending) refresh()
    }
    function refresh() {
        refreshPending = false
        // 不可见的消息流不随宿主事件反复取索引，也不能保留上一会话的成果入口。
        if (!visible) {
            if (session) { index = ({}); session = ""; revision = -1; monitorAccess = false }
            return
        }
        if (session !== controller.currentSessionId) monitorAccess = false
        session = controller.currentSessionId
        const next = visible && !controller.previewMode ? controller.teamRuntime?.taskMessageIndex() || ({}) : ({})
        if (JSON.stringify(index) !== JSON.stringify(next)) index = next
        const first = Object.keys(next)[0]
        revision = first ? next[first].directoryRevision : -1
        // 失权后仍需在当前会话发现权限恢复，普通聊天不启动探测。
        if (first) monitorAccess = true
    }
    function show(entry) {
        refresh()
        if (matches(entry)) documentRequested(entry)
    }
    function showAcceptance(request, files) {
        if (!visible || controller.previewMode || !request.id) return
        const source = controller.teamRuntime.participationContext(controller.currentSessionId)
        if (source.kind !== 2 || source.id !== request.id || source.session !== controller.currentSessionId) return
        documentRequested({ session: source.session, request: source.id, task: source.task,
                            member: source.reportMember || "", employee: source.employee || "",
                            digest: source.reportDigest, round: source.round, listing: files,
                            directoryRevision: source.directoryRevision })
    }
    Component.onCompleted: scheduleRefresh()
    onVisibleChanged: scheduleRefresh()
    Connections {
        target: links.controller.messages
        function onModelReset() { links.scheduleRefresh() }
        function onRowsInserted() { links.scheduleRefresh() }
        function onRowsRemoved() { links.scheduleRefresh() }
    }
    Connections {
        target: links.controller.teamRuntime
        function onChanged() { links.scheduleRefresh() }
    }
    Connections {
        target: links.controller
        function onTeamRuntimeChanged() { links.scheduleRefresh() }
        function onSessionChanged() {
            if (!links.visible) return
            if (links.controller.previewMode || links.session !== links.controller.currentSessionId) {
                links.index = ({})
            }
            links.scheduleRefresh()
        }
    }
    Timer {
        interval: 2000
        repeat: true
        running: links.visible && links.monitorAccess && !links.controller.previewMode
        // 空闲时只检测权限目录变化，不周期性扫描全部消息或重算成果摘要。
        onTriggered: {
            if (links.revision < 0 || !links.controller.teamRuntime?.taskMessageAccessCurrent(links.revision)) links.refresh()
        }
    }
}
