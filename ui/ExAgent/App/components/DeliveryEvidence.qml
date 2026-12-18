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
    readonly property var remaining: verification.missing || evidence?.missing || []
    readonly property var resolved: verification.resolved || []
    required property var task
    signal supplement()
    property bool expanded: false
    property bool condensed: false
    readonly property bool showSummary: !condensed || historical || !!remaining.length || expanded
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
                root.batch.deliveryTask === root.task.id ? Graph.runLabel(root.batch) :
                root.batch.deliveryOutcome === Graph.Accepted ? "已验收" :
                root.batch.deliveryOutcome === Graph.Deferred ? "暂缓交付" : "未确认验收")
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        font.pixelSize: 12; color: Design.Theme.secondary; wrapMode: Text.Wrap
        textFormat: Text.PlainText
        visible: root.showSummary
        text: !root.evidence ? Design.UiText.get("验证范围未记录，请打开报告核对") :
            Design.UiText.format(root.resolved.length ? "原报告    已验 %1    ·    未验 %2" : "员工回报    已验 %1    ·    未验 %2",[
                root.evidence.checked.join("、") || Design.UiText.get("未列出"),
                root.evidence.missing.join("、") || Design.UiText.get("未列出")])
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        visible: !!text && root.showSummary
        font.pixelSize: 12; color: Design.Theme.secondary
        wrapMode: Text.Wrap; textFormat: Text.PlainText
        text: [root.verification.version ? Design.UiText.get("原交付") + " " + root.verification.version.slice(0,8) : "",
               root.resolved.length ? Design.UiText.format("已补验 %1 项", [root.resolved.length]) + " · " + root.resolved.join("、") : "",
               root.remaining.length ? Design.UiText.get("待补验") + " " + root.remaining.join("、") : ""].filter(Boolean).join(" · ")
    }
    Flow {
        Layout.fillWidth: true
        spacing: 8
        visible: !!root.evidence
        Design.DialogAction {
            visible: root.condensed || !!root.evidence?.changes.length
            quiet: true; palette.windowText: Design.Theme.accent; leftPadding: 0
            text: Design.UiText.get(root.condensed ? (root.expanded ? "收起依据" : "查看依据") : (root.expanded ? "收起差异" : "查看差异"))
            onClicked: root.expanded = !root.expanded
        }
        Design.DialogAction {
            visible: !!root.remaining.length && !root.historical && !root.batch.sourceLock &&
                root.batch.latestRevision === root.delivery.revision
            enabled: !root.pending && root.delivery.runtime.writable
            quiet: true; palette.windowText: Design.Theme.accent; leftPadding: 0
            text: Design.UiText.get(root.pending ? "补验进行中" : "仅补验缺项")
            onClicked: root.supplement()
        }
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        visible: root.expanded && !!text
        font.pixelSize: 13; color: Design.Theme.text; wrapMode: Text.Wrap
        textFormat: Text.PlainText
        text: root.expanded && root.evidence?.changes.length ? Design.UiText.get("员工回报") + " · " + root.evidence.changes.join("\n") : ""
    }
}
