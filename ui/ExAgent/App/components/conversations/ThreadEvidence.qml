pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ExAgent.App as Design
import "EvidenceReceipt.js" as Evidence

// 依据只来自当前交付报告，收起或撤权后清空。原报告和同版本补验分开标明。
ColumnLayout {
    id: evidence
    required property var delivery
    readonly property var batch: delivery.batch
    readonly property var report: delivery.rows.find(t => t.id === batch.deliveryTask && t.report === 1)
    readonly property bool activeReader: visible && !!report && delivery.observing &&
        delivery.controller.currentProjectId === delivery.projectId
    property var checks: []
    property string digest: ""
    spacing: 14
    function reload() {
        const d = delivery
        const row = report
        const details = activeReader ? d.runtime.workflowGraphTaskDetails(batch.id, row.id) : null
        const doc = details?.document
        const allowed = !!doc?.digest && doc.id === row.id && details.task?.project === d.projectId &&
            details.task?.memberId === row.member
        digest = allowed ? doc.digest : ""
        const receipt = allowed ? Evidence.read(doc.source) : null
        const proof = details?.verification
        const result = []
        if (receipt && proof?.version && proof.version === batch.deliveryVersion) {
            // checked 只表示执行过。返工或缺证时不得把已检查项渲染为通过。
            const label = batch.deliveryDecision === 1 ? "原报告通过" : "原报告已验"
            for (const title of receipt.checked) result.push({title, label})
            // 返工需要责任节点修改，不能误导用户发起同版补验。
            const unresolved = batch.deliveryDecision === 2 ? "返工问题" : "待补验"
            for (const title of receipt.missing)
                result.push({title, label:proof.resolved?.includes(title) ? "补验通过" : unresolved})
        }
        if (JSON.stringify(checks) !== JSON.stringify(result)) checks = result
    }
    onBatchChanged: { checks = []; digest = ""; Qt.callLater(reload) }
    onActiveReaderChanged: if (!activeReader) { checks = []; digest = "" } else Qt.callLater(reload)
    Component.onCompleted: reload()
    Timer {
        interval: 2000; repeat: true; running: evidence.activeReader
        onTriggered: {
            const row = evidence.report
            if (row && evidence.delivery.runtime.employeeDocumentVersions(row.member,row.id)
                    .some(v => v.id === row.id) !== !!evidence.digest) evidence.reload()
        }
    }
    signal collapse()
    property Flickable selectionView: null
    Design.EvidenceReader {
        Layout.fillWidth: true; Layout.minimumWidth: 0
        visible: evidence.activeReader && !!evidence.digest && evidence.checks.length > 0
        onCollapse: evidence.collapse()
        delivery: evidence.delivery
        selectionView: evidence.selectionView
        version: evidence.batch.deliveryVersion || ""
        groups: ["返工问题","待补验","补验通过","原报告通过","原报告已验"].map(label => ({
            title: Design.UiText.get(label),
            attention: label === "返工问题" || label === "待补验",
            items: evidence.checks.filter(row => row.label === label).map(row => row.title)
        })).filter(group => group.items.length > 0)
    }
    Design.InterfaceLabel {
        visible: !evidence.checks.length
        Layout.fillWidth: true
        text: Design.UiText.get(evidence.digest ? "暂无可查看的验证依据" : "报告当前不可读，请核对权限。")
        color: Design.Theme.secondary; font.pixelSize: Design.Theme.bodySize; wrapMode: Text.Wrap
    }
}
