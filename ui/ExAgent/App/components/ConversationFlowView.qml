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
    property bool inspecting: false
    signal sessionRequested(string session)
    // 与原工作区同尺寸显示冻结流程图，不重建底层会话，也不进入编辑器。
    x: 0; y: 0; width: parent.width; height: parent.height
    modal: true; dim: false; focus: true; padding: 0
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    background: Rectangle { color: Design.Theme.background }
    onProjectIdChanged: if (visible) close()
    function show(id) {
        const record = controller.teamRuntime.workflowGraphRunDetails(id)
        if (!record.id || record.project !== projectId) return
        snapshot = record
        inspecting = false
        open()
    }
    // 冻结的是图版本，执行状态仍以同一批次为准。项目或批次失效立即关闭。
    Connections {
        target: root.controller.teamRuntime
        function onChanged() {
            if (root.visible && !refresh.running) refresh.start()
        }
    }
    Timer {
        id: refresh
        interval: 180
        onTriggered: {
            if (!root.visible || !root.snapshot.id) return
            const next = root.controller.teamRuntime.workflowGraphRunDetails(root.snapshot.id)
            if (next.project !== root.projectId || next.id !== root.snapshot.id) { root.close(); return }
            if (JSON.stringify(next)!==JSON.stringify(root.snapshot)) root.snapshot = next
        }
    }
    onClosed: snapshot = ({})
    contentItem: Loader {
        active: root.visible && !!root.snapshot.id
        sourceComponent: root.inspecting ? execution : overview
    }
    Component {
        id: overview
        Design.WorkflowOverview {
            record: Object.assign({},root.snapshot,{revision:root.snapshot.version})
            employees: root.controller.teamRuntime.employeeOverview(root.projectId,"")
            runs: [root.snapshot]
            onBackRequested: root.close()
            onRunRequested: root.inspecting = true
        }
    }
    Component {
        id: execution
        ColumnLayout {
            Design.DialogAction { text: Design.UiText.get("返回会话"); onClicked: root.close() }
            Design.WorkflowGraphRunPane {
                Layout.fillWidth: true
                Layout.fillHeight: true
                controller: root.controller
                runtime: root.controller.teamRuntime
                projectId: root.projectId
                fixedRun: root.snapshot.id || ""
                employees: root.controller.teamRuntime.employeeOverview(root.projectId,"")
                onParticipationRequested: (run, token) => root.participationRequested(run, token)
                onExecutionRequested: session => root.sessionRequested(session)
            }
        }
    }
}
