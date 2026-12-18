pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "ThreadProgress.js" as Progress
import "WorkflowGraph.js" as Graph

Pane {
    id: pane
    required property var delivery
    required property string projectTitle
    signal closeRequested()
    readonly property var batch: delivery.batch
    readonly property var levels: Progress.layers(delivery.rows)
    readonly property bool settled: !!batch.deliveryOutcome
    readonly property int completed: delivery.rows.filter(t => t.state === 4).length +
        (batch.deliveryOutcome === Graph.Accepted ? 1 : 0)
    readonly property int total: delivery.rows.length + delivery.gates.length + (settled ? 1 : 0)
    readonly property bool shortPane: height < 720
    padding: width >= 320 && !shortPane ? 24 : 16
    background: Rectangle { color: Design.Theme.sidebar }
    contentItem: ColumnLayout {
        spacing: 8
        RowLayout {
            Layout.fillWidth: true
            Design.InterfaceLabel {
                Layout.fillWidth: true; Layout.minimumWidth: 0
                text: Design.UiText.get("交付进度")
                font.pixelSize: 16; font.weight: Font.Medium
                color: Design.Theme.text; elide: Text.ElideRight
            }
            Design.InterfaceLabel {
                visible: pane.total > 0
                text: pane.completed + " / " + pane.total
                font.pixelSize: 13; color: Design.Theme.secondary
            }
            Design.IconButton { iconName: "close"; tooltip: Design.UiText.get("收起进度"); onClicked: pane.closeRequested() }
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true; Layout.minimumWidth: 0
            text: pane.projectTitle + "  /  " + Design.UiText.format("需求 v%1",[pane.delivery.revision])
            textFormat: Text.PlainText; elide: Text.ElideRight
            font.pixelSize: 12; color: Design.Theme.secondary
        }
        ScrollView {
            id: scroller
            Layout.fillWidth: true; Layout.fillHeight: true; Layout.minimumHeight: 0
            Layout.topMargin: 12
            contentWidth: availableWidth
            clip: true
            ColumnLayout {
                width: scroller.availableWidth
                spacing: 0
                Repeater {
                    model: pane.levels
                    delegate: Design.ThreadStage {
                        required property var modelData
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        shortPane: pane.shortPane
                        level: modelData
                        delivery: pane.delivery
                    }
                }
                // 普通审批、终审和历史结论分开显示。只有真实等待中的令牌能进入处理会话。
                Repeater {
                    model: pane.settled ? [{name: Design.UiText.get("整体验收")}] : pane.delivery.gates
                    delegate: ColumnLayout {
                        id: gate
                        required property var modelData
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        spacing: 0
                        Rectangle {
                            Layout.alignment: Qt.AlignHCenter
                            implicitWidth: 1; implicitHeight: pane.shortPane ? 20 : 32
                            visible: !!pane.batch.deliveryGate && !!pane.batch.deliveryTask
                            color: Design.Theme.border
                        }
                        ItemDelegate {
                            id: control
                            Layout.topMargin: pane.batch.deliveryGate ? 0 : 12
                            Layout.fillWidth: true; Layout.minimumWidth: 0
                            padding: pane.shortPane ? 10 : 14
                            enabled: !!gate.modelData.id && !pane.settled
                            readonly property string title: pane.batch.deliveryGate ? Design.UiText.get("整体验收") : gate.modelData.name
                            readonly property string label: pane.settled ? pane.delivery.phase : Design.UiText.get("需要你确认")
                            readonly property color ink: pane.batch.deliveryOutcome === Graph.Accepted ?
                                Graph.outcomeColor(pane.batch, Design.Theme) : Design.Theme.warning
                            Accessible.role: Accessible.Button
                            Accessible.name: title + " · " + label
                            background: Rectangle {
                                radius: 7
                                color: Qt.tint(Design.Theme.background, Qt.alpha(control.ink,control.hovered ? 0.13 : 0.055))
                                border.color: control.visualFocus ? Design.Theme.accent : Qt.alpha(control.ink,0.34)
                            }
                            contentItem: ColumnLayout {
                                spacing: 10
                                Design.InterfaceLabel {
                                    Layout.fillWidth: true; Layout.minimumWidth: 0
                                    text: control.title; textFormat: Text.PlainText
                                    font.weight: Font.Medium; color: Design.Theme.text; elide: Text.ElideRight
                                }
                                Design.InterfaceLabel {
                                    text: control.label
                                    font.pixelSize: 12; color: control.ink
                                }
                            }
                            onClicked: pane.delivery.participationRequested(pane.batch.id,gate.modelData.id)
                        }
                    }
                }
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    Layout.topMargin: 16
                    visible: !pane.total || pane.delivery.unresolved || !!pane.delivery.failure || !!pane.delivery.attention
                    text: pane.delivery.failure ? Design.UiText.error(pane.delivery.failure) : pane.delivery.summary
                    textFormat: Text.PlainText; color: Design.Theme.warning; wrapMode: Text.Wrap
                }
                Design.DialogAction {
                    visible: pane.delivery.unresolved
                    text: Design.UiText.get("核对执行")
                    onClicked: pane.delivery.handleAttention()
                }
                Design.ThreadEvidence {
                    id: evidence
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    Layout.topMargin: 30
                    visible: !!pane.batch.deliveryTask
                    delivery: pane.delivery
                }
                Rectangle { Layout.topMargin: pane.shortPane ? 14 : 22; Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.divider }
                Flow {
                    Layout.fillWidth: true; Layout.topMargin: 8
                    spacing: 4
                    Design.DialogAction {
                        visible: !!evidence.digest
                        quiet: true; leftPadding: 0
                        text: Design.UiText.get("查看原报告")
                        palette.windowText: Design.Theme.accent
                        onClicked: pane.delivery.inspect(pane.batch.deliveryTask,true)
                    }
                    Design.DialogAction {
                        quiet: true; leftPadding: 0
                        text: Design.UiText.get("打开完整流程图")
                        palette.windowText: Design.Theme.accent
                        onClicked: pane.delivery.flowRequested(pane.batch.id)
                    }
                    Design.DialogAction {
                        quiet: true; leftPadding: 0
                        text: Design.UiText.get("分工与用量")
                        onClicked: pane.delivery.expanded = true
                    }
                }
            }
        }
    }
}
