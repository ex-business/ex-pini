pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

Design.WorkbenchDialog {
    id: panel
    required property QtObject controller
    readonly property var service: controller.networkWorkers
    readonly property var sshService: controller.ssh
    property var sshHosts: []
    onOpened: {
        if(panel.sshService) {
            const response=panel.sshService.operate("hosts", {})
            sshHosts=response.ok ? (response.result.items || []) : []
        }
    }
    property string feedback
    title: Design.UiText.get("网络 Agent 协作")
    anchors.centerIn: Overlay.overlay
    sizeClass: Design.WorkbenchDialog.Wide
    modal: true
    standardButtons: Dialog.Close
    function run(action, params) {
        const reply = service.operate(action, params)
        feedback = reply.ok ? Design.UiText.get("操作已保存；网络状态会自动更新") : reply.error
    }
    contentItem: ScrollView {
        implicitHeight: Math.min(640, panel.maximumBodyHeight)
        clip: true
        ColumnLayout {
            width: panel.availableWidth
            spacing: 12
            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("通过已配置的 SSH 或局域网节点派发任务。接收端使用自己的工作区与权限；断线后只核对原任务，不自动重跑。"); color: Design.Theme.secondary }
            Design.DialogInput { Layout.fillWidth: true; text: panel.controller.agent.workerHost; readOnly: true; selectByMouse: true; Accessible.name: Design.UiText.get("本机实例 ID") }
            Label { text: Design.UiText.get("连接远端 EX"); font.bold: true }
            Design.DialogInput { id: hostName; Layout.fillWidth: true; placeholderText: Design.UiText.get("主机名称") }
            Design.DialogSelect { id: sshId; Layout.fillWidth: true; model: panel.sshHosts; displayText: currentIndex < 0 ? Design.UiText.get("已配置的 SSH 主机") : currentText; textRole: "name"; valueRole: "id"; Accessible.name: Design.UiText.get("已配置的 SSH 主机") }
            Design.DialogInput { id: remoteId; Layout.fillWidth: true; placeholderText: Design.UiText.get("远端实例 ID") }
            Design.DialogInput { id: program; Layout.fillWidth: true; placeholderText: Design.UiText.get("远端 EX 可执行文件绝对路径") }
            Design.DialogInput { id: endpoint; Layout.fillWidth: true; placeholderText: Design.UiText.get("远端本机控制连接文件绝对路径") }
            Design.DialogAction { text: Design.UiText.get("添加协作主机"); enabled: panel.service && panel.service.ready; onClicked: panel.run("addHost", {name: hostName.text, sshHost: sshId.currentValue || "", instance: remoteId.text, program: program.text, endpoint: endpoint.text}) }
            Repeater {
                model: panel.service ? panel.service.hosts : []
                delegate: RowLayout {
                    id: hostRow
                    required property var modelData
                    Layout.fillWidth: true
                    Label { Layout.fillWidth: true; textFormat: Text.PlainText; text: hostRow.modelData.name + " · " + Design.UiText.get(hostRow.modelData.online === 1 ? "在线" : "未连接"); elide: Text.ElideRight }
                    Design.DialogAction { text: Design.UiText.get("探测"); onClicked: panel.run("probe", {host: hostRow.modelData.id}) }
                }
            }
            Label { text: Design.UiText.get("发布当前会话为 Worker"); font.bold: true }
            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.secondary; text: Design.UiText.get("SSH 发布需信任远端系统账号；局域网发布后还须在节点连接中逐项启用 Worker。实例 ID 仅用于路由，不替代连接授权。权限或工作区变化后需重新发布。"); }
            Design.DialogInput { id: peer; Layout.fillWidth: true; placeholderText: Design.UiText.get("允许派发的监督实例 ID") }
            Design.DialogInput { id: workerLabel; Layout.fillWidth: true; placeholderText: Design.UiText.get("Worker 名称") }
            RowLayout {
                Design.DialogAction { text: Design.UiText.get("逐次审批"); onClicked: panel.run("publish", {session: panel.controller.currentSessionId, peer: peer.text, label: workerLabel.text, labels: [], automatic: 0}) }
                Design.DialogAction { text: Design.UiText.get("允许自动接收"); onClicked: panel.run("publish", {session: panel.controller.currentSessionId, peer: peer.text, label: workerLabel.text, labels: [], automatic: 1}) }
            }
            Repeater {
                model: panel.service ? panel.service.workers : []
                delegate: RowLayout {
                    id: workerRow
                    required property var modelData
                    Layout.fillWidth: true
                    Label { Layout.fillWidth: true; textFormat: Text.PlainText; text: workerRow.modelData.label + " · " + workerRow.modelData.agent; elide: Text.ElideRight }
                    Design.DialogAction { text: Design.UiText.get("撤销发布"); enabled: workerRow.modelData.enabled === 1; onClicked: panel.run("unpublish", {worker: workerRow.modelData.id}) }
                }
            }
            Label { text: Design.UiText.get("自动选择空闲 Worker"); font.bold: true }
            Design.DialogSelect { id: agent; Layout.fillWidth: true; model: ["codex", "openai", "pi", "claude"] }
            Design.DialogInput { id: task; Layout.fillWidth: true; maximumLength: 8192; placeholderText: Design.UiText.get("任务内容") }
            Design.DialogAction { text: Design.UiText.get("创建待审批任务"); enabled: task.text.trim().length > 0; onClicked: panel.run("create", {owner: panel.controller.currentSessionId, text: task.text, agent: agent.currentText, labels: [], decision: 1}) }
            Repeater {
                model: panel.service ? panel.service.jobs : []
                delegate: ColumnLayout {
                    id: job
                    required property var modelData
                    Layout.fillWidth: true
                    Label { Layout.fillWidth: true; textFormat: Text.PlainText; wrapMode: Text.Wrap; text: job.modelData.text }
                    Label { text: Design.UiText.get(["等待可用 Worker", "等待派发审批", "执行中", "已完成", "失败", "待核对"][job.modelData.state]); color: Design.Theme.secondary }
                    Label { Layout.fillWidth: true; visible: text.length > 0; textFormat: Text.PlainText; wrapMode: Text.Wrap; text: job.modelData.detail || ""; color: Design.Theme.secondary }
                    Design.DialogAction { visible: job.modelData.state === 1 && !job.modelData.target; text: Design.UiText.get("批准派发"); onClicked: panel.run("approve", {job: job.modelData.id, allow: 1}) }
                }
            }
            Repeater {
                model: panel.service ? panel.service.receipts : []
                delegate: RowLayout {
                    id: receipt
                    required property var modelData
                    Layout.fillWidth: true
                    Label { Layout.fillWidth: true; textFormat: Text.PlainText; text: receipt.modelData.text || receipt.modelData.id; wrapMode: Text.Wrap }
                    Design.DialogAction { visible: receipt.modelData.state === 1; text: Design.UiText.get("允许执行"); onClicked: panel.run("resolve", {receipt: receipt.modelData.id, allow: 1}) }
                    Design.DialogAction { visible: receipt.modelData.state === 1; text: Design.UiText.get("拒绝"); onClicked: panel.run("resolve", {receipt: receipt.modelData.id, allow: 0}) }
                }
            }
            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; text: panel.service && !panel.service.ready ? panel.service.error : panel.feedback; color: Design.Theme.secondary }
        }
    }
}
