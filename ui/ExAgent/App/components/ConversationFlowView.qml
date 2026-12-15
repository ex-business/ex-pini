pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 只查看当前需求冻结的图。关闭后回到原会话，不打开编辑器或重新选择项目。
Design.WorkbenchDialog {
    id: root
    signal participationRequested(string run, string token)
    required property var controller
    required property string projectId
    property var snapshot: ({})
    property bool inspecting: false
    signal sessionRequested(string session)
    parent: Overlay.overlay
    centered: true
    modal: true
    sizeClass: Design.WorkbenchDialog.Tool
    title: Design.UiText.get("流程")
    function show(id) {
        const record = controller.teamRuntime.workflowGraphRunDetails(id)
        if (!record.id || record.project !== projectId) return
        snapshot = {id:record.id,revision:record.version,graph:record.graph}
        inspecting = false
        open()
    }
    onClosed: snapshot = ({})
    contentItem: Loader {
        active: root.visible && !!root.snapshot.id
        sourceComponent: root.inspecting ? execution : overview
    }
    Component {
        id: overview
        Design.WorkflowOverview {
            record: root.snapshot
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
