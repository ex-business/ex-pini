pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 只查看当前需求冻结的图。关闭后回到原会话，不打开编辑器或重新选择项目。
Popup {
    id: root
    signal participationRequested(string run, string token)
    required property var controller
    required property string projectId
    property var snapshot: ({})
    property var directory: []
    property bool readingDirectory: false
    // 浏览期间任职可能被撤销，两个视图共享同一份当前可见目录。
    function reloadDirectory() {
        if (readingDirectory) return
        readingDirectory = true
        try {
            const next = controller.teamRuntime.employeeOverview(projectId, "")
            if (JSON.stringify(next) !== JSON.stringify(directory)) directory = next
        } finally {
            readingDirectory = false
        }
    }
    property bool inspecting: false
    signal sessionRequested(string session)
    // 与原工作区同尺寸显示冻结流程图，不重建底层会话，也不进入编辑器。
    x: 0; y: 0; width: parent.width; height: parent.height
    modal: true; dim: false; focus: true; padding: 0
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    background: Rectangle { color: Design.Theme.background }
    onProjectIdChanged: if (visible) close()
    property string selectedNode: ""
    function show(id, selected) {
        const record = controller.teamRuntime.workflowGraphRunDetails(id)
        if (!record.id || record.project !== projectId) return
        selectedNode = (record.graph?.nodes || []).some(n => n.id === selected) ? selected : ""
        reloadDirectory()
        snapshot = record
        inspecting = false
        open()
    }
    // 冻结的是图版本，执行状态仍以同一批次为准。项目或批次失效立即关闭。
    Connections {
        target: root.controller.teamRuntime
        function onChanged() {
            if (root.visible && !root.readingDirectory && !refresh.running) refresh.start()
        }
    }
    // 其他窗口可独立更新团队，静止批次不会发运行事件。仅在打开时复核目录。
    Timer {
        interval: 5000
        repeat: true
        running: root.visible && !!root.snapshot.id
        onTriggered: if (!refresh.running) root.reloadDirectory()
    }
    Timer {
        id: refresh
        interval: 180
        onTriggered: {
            if (!root.visible || !root.snapshot.id) return
            const next = root.controller.teamRuntime.workflowGraphRunDetails(root.snapshot.id)
            if (next.project !== root.projectId || next.id !== root.snapshot.id) { root.close(); return }
            root.reloadDirectory()
            if (JSON.stringify(next)!==JSON.stringify(root.snapshot)) root.snapshot = next
        }
    }
    onClosed: { refresh.stop(); snapshot = ({}); directory = [] }
    contentItem: Loader {
        id: stage
        // 只让新内容入场，旧页面立即卸载，避免退出后还可操作上一个批次。
        transform: Design.EntranceMotion {
            id: stageMotion
            targetItem: stage
            ready: stage.status === Loader.Ready
            contentKey: root.inspecting ? "execution" : "overview"
        }
        opacity: stageMotion.contentOpacity
        active: root.visible && !!root.snapshot.id
        sourceComponent: root.inspecting ? execution : overview
    }
    Component {
        id: overview
        Design.WorkflowOverview {
            record: Object.assign({},root.snapshot,{revision:root.snapshot.version})
            employees: root.directory
            runs: [root.snapshot]
            onBackRequested: root.close()
            Component.onCompleted: if (root.selectedNode) showNode(root.selectedNode)
            onRunRequested: { root.selectedNode = selection; root.inspecting = true }
        }
    }
    Component {
        id: execution
        ColumnLayout {
            // 运行消息与对话使用相近行宽，查看节点详情时为进度列留出空间。
            readonly property real inset: Math.max(width < 800 ? 16 : 24, (width - (historyPane.showRunMessages && !historyPane.showConsole ? 800 : 1120)) / 2)
            RowLayout {
                Layout.leftMargin: parent.inset
                Layout.topMargin: 8
                spacing: 8
                Design.DialogAction { text: Design.UiText.get("返回流程图"); onClicked: root.inspecting = false }
                Design.DialogAction { text: Design.UiText.get("返回会话"); onClicked: root.close() }
            }
            Design.WorkflowGraphRunPane {
                id: historyPane
                Layout.leftMargin: parent.inset
                Layout.rightMargin: parent.inset
                Layout.fillWidth: true
                Layout.fillHeight: true
                controller: root.controller
                runtime: root.controller.teamRuntime
                projectId: root.projectId
                fixedRun: root.snapshot.id || ""
                employees: root.directory
                onParticipationRequested: (run, token) => root.participationRequested(run, token)
                onExecutionRequested: session => root.sessionRequested(session)
            }
        }
    }
}
