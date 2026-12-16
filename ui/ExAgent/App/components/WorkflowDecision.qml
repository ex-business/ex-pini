pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 决策依据来自本批次快照。历史条件节点没有记录去向时，不能按下一条消息猜测。
ColumnLayout {
    id: root
    required property var record
    required property var event
    readonly property var graph: record.graph || ({})
    readonly property var node: (graph.nodes || []).find(n => n.id === event?.node)
    readonly property var links: (graph.edges || []).filter(e => e.from === node?.id)
    readonly property var targets: node?.kind === 2 || node?.kind === 4
        ? links.filter(e => e.to === event?.target) : links
    readonly property string destination: targets.map(e => (graph.nodes || []).find(n => n.id === e.to)?.name || "").join(" · ")
    readonly property bool waiting: node?.kind === 5 && event?.state === 2
    readonly property bool manual: node?.kind === 5 && event?.state === 4
    readonly property bool automatic: !!node && node.kind !== 6 && !manual && event?.state === 4 && !!destination
    visible: !!node && (waiting || (event?.state === 4 && node.kind !== 6))
    spacing: 4
    function reason() {
        if (waiting) return Design.UiText.get("仅依赖此审批的后续步骤等待，超时不代表批准。")
        if (manual) return Design.UiText.get("此节点已获人工批准。")
        if (!automatic) return Design.UiText.get("历史记录未保存分支去向，无法核实。")
        if (node.kind === 2) return Design.UiText.get(targets[0].label === "default"
            ? "未命中条件，采用已发布的默认分支。" : "前序结果命中已发布的分支条件。")
        if (node.kind === 3) return Design.UiText.get("按并行连线分派独立分支，汇合后再继续。")
        if (node.kind === 4) return Design.UiText.get(targets[0].label === "body" ? "未达循环上限，继续本轮。" : "已达循环上限，退出循环。")
        return Design.UiText.get("前序任务已完成，按固定版本的唯一连线推进。")
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        font.pixelSize: 13; font.weight: Font.Medium; color: Design.Theme.text
        text: Design.UiText.get(root.automatic ? "自动继续" : root.manual ? "人工批准" : root.waiting ? "审批请求" : "决策依据") + " · v" + root.record.version
        wrapMode: Text.Wrap
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true; textFormat: Text.PlainText; wrapMode: Text.Wrap
        font.pixelSize: 12; color: Design.Theme.secondary
        text: root.reason() + (!root.waiting && root.destination ? "\n" + Design.UiText.get("后续节点") + " · " + root.destination : "")
    }
}
