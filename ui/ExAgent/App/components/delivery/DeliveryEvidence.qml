pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ExAgent.App as Design
import "WorkflowGraph.js" as Graph

ColumnLayout {
    id: root
    required property var delivery
    required property var evidence
    required property var verification
    // 评审的第三种决定是澄清，只有交付验收的第三种决定才表示缺证。
    readonly property bool finalReport: !!batch.deliveryTask && batch.deliveryTask === task.id
    readonly property bool rework: evidence?.decision === 2
    // 进入最终签收前还没有 deliveryTask，按冻结交付版本和等待任务识别缺证。
    readonly property bool waitingHere: batch.waitingReason === 1 && batch.waitingTask === task.id
    readonly property bool missingEvidence: evidence?.decision === 3 && (finalReport || waitingHere || !!verification.version)
    readonly property bool clarify: !missingEvidence && evidence?.decision === 3
    readonly property bool otherReport: !!batch.waitingTask && batch.waitingReason === 1 && !waitingHere
    readonly property string issueTitle: rework ? "返工问题" : clarify ? "待澄清" : otherReport ? "原报告缺项" : "待补验"
    readonly property var remaining: verification.missing || evidence?.missing || []
    readonly property var resolved: verification.resolved || []
    required property var task
    signal supplement()
    property bool expanded: false
    property bool condensed: false
    readonly property bool showSummary: !condensed || historical || !!remaining.length || expanded
    readonly property var checked: evidence?.checked || []
    readonly property var changes: evidence?.changes || []
    // 空回执不提供无内容的展开入口，单独记录的原交付版本仍可查看。
    readonly property bool hasDetails: !!verification.version || remaining.length > 0 ||
        resolved.length > 0 || checked.length > 0 || changes.length > 0
    onHasDetailsChanged: if (!hasDetails) expanded = false
    readonly property string identity: JSON.stringify([batch.id, task.id, delivery.revision])
    onIdentityChanged: expanded = false
    onVisibleChanged: if (!visible) expanded = false
    readonly property var batch: delivery.batch
    readonly property bool historical: batch.latestRevision > delivery.revision
    readonly property bool pending: (batch.supplements || []).some(s =>
        s.sourceTask === task.id && [1,2,7].includes(s.state))
    spacing: 4
    Design.InterfaceLabel {
        Layout.fillWidth: true
        font.pixelSize: 12; color: Design.Theme.secondary; wrapMode: Text.Wrap
        visible: root.showSummary || (root.task.id === root.batch.deliveryTask && !root.delivery.gates.length)
        text: Design.UiText.format("需求 v%1 · 任务已完成",[root.delivery.revision]) + " · " +
            Design.UiText.get(root.historical ? "历史版本" :
                root.finalReport ? Graph.runLabel(root.batch) :
                root.rework ? "评审退回" : root.clarify ? "待澄清" :
                root.missingEvidence ? (root.waitingHere ? "等待新证据" : "原报告缺证") :
                root.evidence?.decision === 1 ? "评审通过" :
                root.batch.deliveryOutcome === Graph.Accepted ? "已验收" :
                root.batch.deliveryOutcome === Graph.Deferred ? "暂缓交付" : "未确认验收")
    }
    Design.InterfaceLabel {
        visible: root.showSummary && !root.evidence
        Layout.fillWidth: true
        text: Design.UiText.get("验证范围未记录，请打开报告核对")
        font.pixelSize: 12; color: Design.Theme.secondary; wrapMode: Text.Wrap
    }
    // 当前缺项由补验结果决定，不再把原报告中的同一份清单重复拼进消息。
    RowLayout {
        visible: root.showSummary && (!!root.evidence || root.remaining.length > 0)
        Layout.fillWidth: true; Layout.minimumWidth: 0
        Layout.topMargin: 5; spacing: 10
        Rectangle {
            Layout.preferredWidth: 3; Layout.fillHeight: true
            radius: 1.5
            color: root.remaining.length ? Design.Theme.warning : Design.Theme.border
        }
        ColumnLayout {
            Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 4
            Flow {
                Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 14
                Design.InterfaceLabel {
                    visible: root.remaining.length > 0
                    text: Design.UiText.get(root.issueTitle) + "  " + root.remaining.length
                    color: Design.Theme.warning; font.pixelSize: 13; font.weight: Font.Medium
                }
                Design.InterfaceLabel {
                    visible: root.checked.length > 0
                    text: Design.UiText.get("已验") + "  " + root.checked.length
                    color: Design.Theme.secondary; font.pixelSize: 13
                }
                Design.InterfaceLabel {
                    visible: root.resolved.length > 0
                    text: Design.UiText.format("已补验 %1 项", [root.resolved.length])
                    color: Design.Theme.secondary; font.pixelSize: 13
                }
                Design.InterfaceLabel {
                    visible: !root.checked.length && !root.remaining.length && !root.resolved.length
                    text: Design.UiText.get("验证范围未记录，请打开报告核对")
                    font.pixelSize: 12; color: Design.Theme.secondary
                }
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true; Layout.minimumWidth: 0
                visible: !root.expanded && root.remaining.length > 0
                text: root.remaining[0] || ""
                font.pixelSize: 13; color: Design.Theme.text
                textFormat: Text.PlainText; elide: Text.ElideRight
            }
        }
    }
    Flow {
        Layout.fillWidth: true; Layout.minimumWidth: 0
        spacing: 8
        visible: root.hasDetails
        Design.DialogAction {
            quiet: true; palette.windowText: Design.Theme.accent; leftPadding: 0
            text: Design.UiText.get(root.expanded ? "收起依据" : "查看依据")
            onClicked: root.expanded = !root.expanded
        }
        Design.DialogAction {
            visible: !!root.evidence && !root.rework && !root.clarify && !root.otherReport && !!root.verification.version && !!root.remaining.length && !root.historical && !root.batch.sourceLock &&
                root.batch.latestRevision === root.delivery.revision
            enabled: !root.pending && root.delivery.runtime.writable
            quiet: true; palette.windowText: Design.Theme.accent; leftPadding: 0
            text: Design.UiText.get(root.pending ? "补验进行中" : "仅补验缺项")
            onClicked: root.supplement()
        }
    }
    // 收起时卸载长清单；展开时按原始条目换行，保留完整证据和批次来源。
    component EvidenceGroup: ColumnLayout {
        required property string title
        required property var entries
        Layout.fillWidth: true; Layout.minimumWidth: 0
        visible: entries.length > 0; spacing: 4
        Design.InterfaceLabel {
            text: parent.title; color: Design.Theme.text
            font.pixelSize: 13; font.weight: Font.Medium
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true; Layout.minimumWidth: 0
            text: "•  " + parent.entries.join("\n•  ")
            color: Design.Theme.secondary; font.pixelSize: 13
            textFormat: Text.PlainText; wrapMode: Text.Wrap
        }
    }
    Loader {
        Layout.fillWidth: true; Layout.minimumWidth: 0
        active: root.expanded && root.visible && root.hasDetails
        visible: active
        sourceComponent: ColumnLayout {
            spacing: 12
            Design.InterfaceLabel {
                visible: !!root.verification.version
                text: Design.UiText.get("原交付") + "  " + (root.verification.version || "").slice(0,8)
                textFormat: Text.PlainText; font.pixelSize: 12; color: Design.Theme.secondary
            }
            EvidenceGroup { title: Design.UiText.get(root.issueTitle); entries: root.remaining }
            EvidenceGroup { title: Design.UiText.format("已补验 %1 项",[root.resolved.length]); entries: root.resolved }
            EvidenceGroup { title: Design.UiText.get("原报告已验"); entries: root.checked }
            EvidenceGroup { title: Design.UiText.get(root.rework ? "整改要求" : "变更说明"); entries: root.changes }
        }
    }
}
