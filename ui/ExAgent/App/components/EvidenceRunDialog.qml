pragma ComponentBehavior: Bound
import QtQuick
import "EvidenceReceipt.js" as Evidence
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Design.WorkbenchDialog {
    id: dialog
    required property var runtime
    required property string projectId
    property string sourceProject: ""
    property var source: ({})
    property var versions: []
    property string failure: ""
    signal launched(string run)
    title: Design.UiText.get("发起补证")
    sizeClass: source.missing ? Design.WorkbenchDialog.Normal : Design.WorkbenchDialog.Compact
    anchors.centerIn: Overlay.overlay
    modal: true
    onProjectIdChanged: if (visible) close()
    function show(item) {
        source = item
        sourceProject = projectId
        const saved = runtime.workflowGraph(projectId)
        versions = item.missing ? (saved.versions || []).filter(Evidence.focused) : (saved.versions || [])
        // 不默认重跑原流程，必须明确选择补证所用的发布版本。
        version.currentIndex = item.missing && versions.length === 1 ? 0 : -1
        goal.text = item.missing ? Design.UiText.format("仅补验以下缺项，不重复开发或已验项：%1",[item.missing.join("；")]) : ""
        failure = saved.error || (versions.length ? "" : item.missing ? "请先发布仅含一名验证员工和结束节点的补验流程。" : "先在设计模式校验并发布版本，再运行固定快照。")
        open()
    }
    contentItem: ColumnLayout {
        spacing: 12
        Label {
            Layout.fillWidth: true
            text: [dialog.source.title,dialog.source.sourceLabel].filter(Boolean).join(" · ")
            textFormat: Text.PlainText; wrapMode: Text.Wrap
            color: Design.Theme.text; font.pixelSize: 13
        }
        Design.DialogSelect {
            id: version
            Layout.fillWidth: true
            model: dialog.versions.map(v => "v"+v.revision+" · "+v.createdAt.slice(0,10) +
                (dialog.source.missing ? " · " + v.graph.nodes.find(n => n.kind === 1).name : ""))
            displayText: currentIndex < 0 ? Design.UiText.get("补证流程") : currentText
            Accessible.name: Design.UiText.get("补证流程")
        }
        ScrollView {
            visible: !!dialog.source.missing
            Layout.fillWidth: true; Layout.fillHeight: true; Layout.minimumHeight: 0
            clip: true
            contentWidth: availableWidth
            TextArea {
                readOnly: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                color: Design.Theme.text; font.pixelSize: 13
                text: {
                    if (!dialog.source.missing || !dialog.visible) return ""
                    const node = dialog.versions[version.currentIndex]?.graph.nodes.find(n => n.kind === 1)
                    if (!node) return goal.text
                    const person = dialog.runtime.employeeOverview(dialog.projectId,"").find(e => e.id === node.employee)
                    return [person?.name || node.employee,node.name,node.prompt,goal.text].join("\n\n")
                }
            }
        }
        Design.DialogInput {
            visible: !dialog.source.missing
            id: goal
            Layout.fillWidth: true; maximumLength: 4096
            placeholderText: Design.UiText.get("补证目标")
            Accessible.name: placeholderText
        }
        Label {
            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: 12
            text: Design.UiText.get("将运行所选版本并关联原任务，可能消耗模型额度。")
            color: Design.Theme.secondary
        }
        Label {
            Layout.fillWidth: true; wrapMode: Text.Wrap; visible: !!text
            textFormat: Text.PlainText; text: Design.UiText.error(dialog.failure)
            color: Design.Theme.danger
        }
    }
    footer: Design.WorkbenchDialogActions {
        primaryText: Design.UiText.get("启动补证")
        primaryEnabled: dialog.runtime.writable && version.currentIndex >= 0 && !!goal.text.trim()
        onCancelled: dialog.close()
        onPrimaryRequested: {
            if (dialog.projectId !== dialog.sourceProject) return
            const run = dialog.runtime.startEvidenceGraph(dialog.sourceProject,
                dialog.versions[version.currentIndex]?.revision || 0,goal.text,
                dialog.source.workflow,dialog.source.id,!!dialog.source.missing)
            if (!run) { dialog.failure = dialog.runtime.error; return }
            dialog.close()
            dialog.launched(run)
        }
    }
}
