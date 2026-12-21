pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "WorkflowGraph.js" as Graph

ColumnLayout {
    id: stage
    required property bool shortPane
    required property var level
    required property var delivery
    readonly property bool pair: level.tasks.length === 2 && width >= 260
    spacing: 0
    Item {
        id: lines
        Layout.fillWidth: true
        Layout.preferredHeight: stage.shortPane ? 24 : 38
        visible: stage.level.upstream > 0
        readonly property color stroke: Design.Theme.border
        readonly property bool join: stage.level.upstream === 2 && width >= 260
        readonly property real offset: (width + 16) / 4
        Rectangle {
            visible: lines.join || stage.pair
            width: 2 * lines.offset; height: 1
            anchors.centerIn: parent
            color: lines.stroke
        }
        Repeater {
            model: 2
            delegate: Rectangle {
                required property int index
                width: 1; height: lines.height / 2
                y: index * height
                x: Math.round(lines.width / 2)
                visible: index === 0 ? !lines.join : !stage.pair
                color: lines.stroke
            }
        }
        Repeater {
            model: lines.join || stage.pair ? 2 : 0
            delegate: Rectangle {
                required property int index
                width: 1; height: lines.height / 2
                x: Math.round(lines.width / 2 + (index ? 1 : -1) * lines.offset)
                y: lines.join ? 0 : height
                color: lines.stroke
            }
        }
    }
    GridLayout {
        Layout.fillWidth: true
        Layout.topMargin: !lines.visible && stage.level.separate ? 14 : 0
        columns: stage.pair ? 2 : 1
        columnSpacing: 16; rowSpacing: 8
        Repeater {
            model: stage.level.tasks
            delegate: ItemDelegate {
                id: tile
                required property var modelData
                readonly property var d: stage.delivery
                readonly property bool finalReport: modelData.id === d.batch.deliveryTask
                readonly property string title: [stage.pair ? "" : d.name(modelData),d.taskLabel(modelData)].filter(Boolean).join("  ·  ")
                readonly property string status: !finalReport ? d.status(modelData)
                    : d.batch.deliveryDecision === 1 ? Design.UiText.get("已通过") +
                        (d.batch.deliverySupplemented ? "  ·  " + Design.UiText.format("已补验 %1 项",[d.batch.deliverySupplemented]) : "")
                    : Design.UiText.get(d.batch.deliveryDecision === 2 ? "需要返工" : "验证证据不足")
                readonly property color ink: Graph.progressColor({state:modelData.state,
                    running:[2,3].includes(modelData.state),attention:!!modelData.signal ||
                        [5,7,8].includes(modelData.state) || modelData.treeState === 3 ||
                        (finalReport && d.batch.deliveryDecision !== 1)},Design.Theme)
                Layout.fillWidth: true; Layout.minimumWidth: 0; Layout.preferredWidth: 1
                Layout.preferredHeight: stage.shortPane ? 72 : 80
                padding: stage.shortPane ? 10 : 14
                Accessible.role: Accessible.Button
                // 排队中的节点还没有员工消息，提示与 inspect 的实际跳转保持一致。
                Accessible.name: [title, status, Design.UiText.get(modelData.hasRun === 1
                                  ? "打开员工会话" : "打开完整流程图")].join(" · ")
                ToolTip.visible: hovered && (modelData.hasRun !== 1 || caption.truncated || stateText.truncated)
                ToolTip.text: Accessible.name.replace(/&/g,"&amp;").replace(/</g,"&lt;")
                background: Rectangle {
                    radius: 7
                    color: tile.hovered ? Design.Theme.hover : Design.Theme.background
                    border.color: tile.visualFocus ? Design.Theme.accent : Design.Theme.border
                }
                contentItem: ColumnLayout {
                    spacing: 8
                    Design.InterfaceLabel {
                        id: caption
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        text: tile.title; textFormat: Text.PlainText
                        font.pixelSize: 13; font.weight: Font.Medium; color: Design.Theme.text
                        elide: Text.ElideRight
                    }
                    RowLayout {
                        Layout.fillWidth: true; spacing: 6
                        Rectangle { implicitHeight: 7; implicitWidth: 7; radius: 4; color: tile.ink }
                        Design.InterfaceLabel {
                            id: stateText
                            Layout.fillWidth: true; Layout.minimumWidth: 0
                            text: tile.status; color: tile.ink; font.pixelSize: 12
                            elide: Text.ElideRight
                        }
                    }
                }
                onClicked: d.inspect(modelData.id,false)
            }
        }
    }
}
