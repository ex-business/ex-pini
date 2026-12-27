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
    // 同批终验已通过时，开发自检的缺项仅作为原始记录保留，不再向用户提供重复补验入口。
    readonly property bool priorReport: !!batch.deliveryTask && !finalReport && batch.deliveryDecision === 1 && !waitingHere
    readonly property string issueTitle: rework ? "返工问题" : clarify ? "待澄清" : (otherReport || priorReport) ? "原报告缺项" : "待补验"
    readonly property var remaining: verification.missing || evidence?.missing || []
    readonly property var resolved: verification.resolved || []
    required property var task
    signal supplement()
    property bool expanded: false
    property bool condensed: false
    property Flickable selectionView: null
    readonly property bool showSummary: !condensed || historical || !!remaining.length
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
        font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary; wrapMode: Text.Wrap
        visible: root.showSummary || (root.task.id === root.batch.deliveryTask && !root.delivery.gates.length)
        text: Design.UiText.format("需求 v%1 · 任务已完成",[root.delivery.revision]) + " · " +
            Design.UiText.get(root.historical ? "历史版本" :
                root.finalReport ? Graph.runLabel(root.batch) :
                root.rework ? "评审退回" : root.clarify ? "待澄清" :
                root.priorReport && root.remaining.length ? "原报告 · 本批终验已通过" :
                root.missingEvidence ? (root.waitingHere ? "等待新证据" : "原报告缺证") :
                root.evidence?.decision === 1 ? "评审通过" :
                root.batch.deliveryOutcome === Graph.Accepted ? "已验收" :
                root.batch.deliveryOutcome === Graph.Deferred ? "暂缓交付" : "未确认验收")
    }
    Design.InterfaceLabel {
        visible: root.showSummary && !root.evidence
        Layout.fillWidth: true
        text: Design.UiText.get("验证范围未记录，请打开报告核对")
        font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary; wrapMode: Text.Wrap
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
                    color: Design.Theme.text; font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium
                }
                Design.InterfaceLabel {
                    visible: root.checked.length > 0
                    text: Design.UiText.get("已验") + "  " + root.checked.length
                    color: Design.Theme.secondary; font.pixelSize: Design.Theme.bodySize
                }
                Design.InterfaceLabel {
                    visible: root.resolved.length > 0
                    text: Design.UiText.format("已补验 %1 项", [root.resolved.length])
                    color: Design.Theme.secondary; font.pixelSize: Design.Theme.bodySize
                }
                Design.InterfaceLabel {
                    visible: !root.checked.length && !root.remaining.length && !root.resolved.length
                    text: Design.UiText.get("验证范围未记录，请打开报告核对")
                    font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
                }
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true; Layout.minimumWidth: 0
                visible: root.remaining.length > 0
                text: root.remaining[0] || ""
                font.pixelSize: Design.Theme.bodySize; color: Design.Theme.text
                textFormat: Text.PlainText; elide: Text.ElideRight
            }
        }
    }
    readonly property bool canSupplement: !!root.evidence && !root.rework && !root.clarify && !root.otherReport && !root.priorReport && !!root.verification.version && !!root.remaining.length && !root.historical && !root.batch.sourceLock &&
                root.batch.latestRevision === root.delivery.revision
    Flow {
        Layout.fillWidth: true; Layout.minimumWidth: 0
        spacing: 8
        visible: root.hasDetails
        Design.DialogAction {
            quiet: true; palette.windowText: Design.Theme.accent; leftPadding: 0
            text: Design.UiText.get(root.expanded ? "收起验收依据" : "查看依据")
            onClicked: root.expanded = !root.expanded
        }
        Design.DialogAction {
            visible: root.waitingHere && root.delivery.canResumeEvidence && !root.historical
            quiet: true; palette.windowText: Design.Theme.accent; leftPadding: 0
            text: Design.UiText.get("提交证据")
            onClicked: root.delivery.requestEvidence(root.task.id)
        }
        Design.DialogAction {
            visible: root.canSupplement
            enabled: visible && !root.pending && root.delivery.runtime.writable
            quiet: true; palette.windowText: Design.Theme.accent; leftPadding: 0
            text: Design.UiText.get(root.pending ? "补验进行中" : root.waitingHere ? "另开补证流程" : "仅补验缺项")
            onClicked: root.supplement()
        }
    }
    // 按原顺序保留每一项。复制全部不受预览条数限制，正文只允许显示转义后的报告文本。
    readonly property var groups: [
        { title: Design.UiText.get(issueTitle), items: remaining, attention: true },
        { title: Design.UiText.get("已补验"), items: resolved },
        { title: Design.UiText.get("已核对项"), items: checked },
        { title: Design.UiText.get(rework ? "整改要求" : "变更说明"), items: changes }
    ].filter(group => group.items.length > 0)
    Design.RevealSection {
        id: disclosure
        contentKey: root.identity
        Layout.topMargin: 4
        available: root.visible && root.hasDetails && root.delivery.observing
        expanded: root.expanded
        Loader {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            active: disclosure.displayed
            sourceComponent: Design.EvidenceReader {
                delivery: root.delivery
                headerCollapse: false
                groups: root.groups
                version: root.verification.version || ""
                selectionView: root.selectionView
            }
        }
    }
}
