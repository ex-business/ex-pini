pragma ComponentBehavior: Bound
import QtQuick
import "WorkflowGraph.js" as Graph
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Pane {
    id: root
    required property var record
    // 只有独立流程页使用窗口顶栏，模态流程图的返回操作必须留在弹层内。
    property bool useWindowHeading: false
    required property var employees
    required property var runs
    signal backRequested()
    signal runRequested(string run)
    property string selection: ""
    property bool listing: false
    readonly property var graph: {
        const source = record.graph || {}
        if (!record.staffing) return source
        return Object.assign({}, source, {nodes: (source.nodes || []).map(n =>
            Object.assign({}, n, {employee: Graph.assignedMember(record, n)}))})
    }
    readonly property var nodes: graph.nodes || []
    readonly property var node: nodes.find(n => n.id === selection)
    readonly property bool compact: width < 800
    readonly property bool showPanel: listing || !!node
    function showNode(id) {
        const area = detail.contentItem as Flickable
        if (selection !== id && area) area.contentY = area.originY
        selection = id
        listing = false
        Qt.callLater(() => canvas.reveal(id))
    }
    function dismiss() {
        if (showPanel) { selection = ""; listing = false }
        else backRequested()
    }
    Shortcut { sequence: "Escape"; enabled: root.visible; onActivated: root.dismiss() }
    padding: 0
    background: Rectangle { color: Design.Theme.background }
    component Caption: Design.InterfaceLabel {
        Layout.fillWidth: true; Layout.minimumWidth: 0
        textFormat: Text.PlainText; wrapMode: Text.Wrap
        color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize
    }
    contentItem: ColumnLayout {
        spacing: 12
        Design.ConversationHeaderTitle {
            promote: root.useWindowHeading
            Layout.leftMargin: root.useWindowHeading ? 0 : root.compact ? 16 : 24
            Layout.rightMargin: Layout.leftMargin
            Layout.topMargin: root.useWindowHeading ? 0 : 8
            Layout.fillWidth: true
            subtitle: Design.UiText.get("流程") + "  /  " + Design.UiText.get("只读") + "  ·  v" + (root.record.revision || 0)
            title: (root.graph.name ? root.graph.name + " · " : "") + Design.UiText.get("流程总览")
            actions: Design.DialogAction {
                text: Design.UiText.get("返回会话")
                onClicked: root.backRequested()
            }
        }
        RowLayout {
            Layout.leftMargin: root.compact ? 16 : 24; Layout.rightMargin: root.compact ? 16 : 24
            Layout.fillWidth: true
            Caption {
                text: root.nodes.length ? Design.UiText.get("选择节点查看详情，虚线表示反向连线。") :
                    (root.record.error || Design.UiText.get("当前项目暂无流程图"))
            }
            Design.DialogAction {
                visible: root.nodes.length > 0
                text: Design.UiText.get("节点列表")
                onClicked: { root.selection = ""; root.listing = !root.listing }
            }
            Design.DialogAction {
                visible: root.runs.length > 0
                text: Design.UiText.get("查看运行")
                onClicked: root.runRequested(root.runs[0].id)
            }
        }
        RowLayout {
            Layout.leftMargin: 0; Layout.rightMargin: 0
            Layout.fillHeight: true; Layout.fillWidth: true
            spacing: 12
            Rectangle {
                visible: !root.compact || !root.showPanel
                Layout.fillWidth: true; Layout.fillHeight: true; Layout.minimumWidth: 0
                radius: Design.Theme.controlRadius; color: Design.Theme.background
                Design.WorkflowOverviewCanvas {
                    id: canvas
                    anchors.fill: parent
                    progress: root.record.history ? Graph.progressRecords(root.record,root.employees,s=>Design.UiText.get(s)) : []
                    graph: root.graph; employees: root.employees; selected: root.selection
                    onInspect: id => root.showNode(id)
                }
            }
            // 宽窗保留节点图与详情并排，窄窗沿用单主体和返回路径。
            Pane {
                id: inspector
                visible: root.showPanel
                // 仅切换列表或选中节点时入场，进度轮询不重播。
                transform: Design.EntranceMotion {
                    id: panelMotion
                    targetItem: inspector
                    horizontal: true
                    contentKey: root.listing ? "list" : "node:" + root.selection
                }
                opacity: panelMotion.contentOpacity
                Layout.fillHeight: true; Layout.fillWidth: root.compact
                Layout.preferredWidth: Math.max(264, Design.Theme.bodySize * 18); Layout.minimumWidth: 0
                padding: 16
                background: Rectangle { color: Design.Theme.sidebar }
                contentItem: ColumnLayout {
                    spacing: 16
                    Design.ConversationContextHeading {
                        Layout.fillWidth: true
                        title: Design.UiText.get(root.listing ? "节点列表" : "节点详情")
                        onCloseRequested: root.dismiss()
                    }
                    ListView {
                        id: list
                        visible: root.listing
                        Layout.fillWidth: true; Layout.fillHeight: true
                        clip: true
                        model: root.nodes
                        ScrollBar.vertical: ScrollBar {}
                        delegate: Design.DialogAction {
                            required property var modelData
                            width: list.width - 10; quiet: true
                            text: modelData.name
                            onClicked: root.showNode(modelData.id)
                        }
                    }
                    ScrollView {
                        id: detail
                        visible: !!root.node; clip: true
                        Layout.fillWidth: true; Layout.fillHeight: true
                        contentWidth: availableWidth
                        ColumnLayout {
                            width: detail.availableWidth; spacing: 12
                            Caption { text: root.node?.name || ""; color: Design.Theme.text; font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium }
                            Caption { text: Design.UiText.get(["","数字员工","条件分支","并行","循环","人工审批","结束"][root.node?.kind || 0] || "节点") }
                            Caption {
                                visible: root.node?.kind === 1
                                text: root.employees.find(e => e.id === root.node?.employee)?.name || Design.UiText.get("未配置员工")
                                color: Design.Theme.text; font.pixelSize: Design.Theme.bodySize
                            }
                            Caption {
                                visible: !!text; text: root.node?.prompt || ""
                                font.pixelSize: Design.Theme.bodySize; color: Design.Theme.text
                                lineHeightMode: Text.FixedHeight; lineHeight: Design.Theme.bodyLineHeight
                            }
                            Caption { visible: root.node?.kind === 4; text: Design.UiText.get("循环上限") + " · " + root.node?.limit }
                            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
                            Caption { text: Design.UiText.get("连线与条件") }
                            Repeater {
                                model: (root.graph.edges || []).filter(e => e.from === root.selection || e.to === root.selection)
                                delegate: Caption {
                                    required property var modelData
                                    text: (root.nodes.find(n => n.id === modelData.from)?.name || modelData.from) + " → " +
                                          (root.nodes.find(n => n.id === modelData.to)?.name || modelData.to) +
                                          (modelData.label ? " · " + modelData.label : "")
                                }
                            }
                        }
                    }
                }
            }
        }
        RowLayout {
            visible: root.nodes.length && (!root.compact || !root.showPanel)
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            Design.IconButton { iconName: "minus"; tooltip: Design.UiText.get("缩小"); onClicked: canvas.setZoom(canvas.zoom - 0.1) }
            Design.DialogAction { quiet: true; text: Math.round(canvas.zoom * 100) + "%"; onClicked: canvas.setZoom(1) }
            Design.IconButton { iconName: "plus"; tooltip: Design.UiText.get("放大"); onClicked: canvas.setZoom(canvas.zoom + 0.1) }
            Design.DialogAction { text: Design.UiText.get("适合画布"); onClicked: canvas.setZoom(0) }
        }
    }
}
