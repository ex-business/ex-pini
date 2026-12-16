pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id: pane
    required property var runtime
    required property var choices
    required property var batches
    property string error: ""
    property bool configuring: false
    readonly property var roots: batches.filter(b => b.planned === 1 && !policies.some(p => p.rounds.some(r => r.workflow === b.id)))
    readonly property var snapshot: runtime ? runtime.data : ({})
    readonly property var policies: snapshot.replanning || []
    spacing: 8
    Design.InterfaceLabel {
        text: Design.UiText.get("审查返工自动重规划")
        font.bold: true
        color: Design.Theme.text
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        color: Design.Theme.secondary
        text: Design.UiText.get("启用后自动运行只读规划，最多三轮；取消原批次未开始的任务，已完成结果保留。新批次仍需确认，失败或未知结果不自动重试。")
    }
    Design.DialogAction {
        text: Design.UiText.get(pane.configuring ? "收起重规划配置" : "配置自动重规划")
        onClicked: pane.configuring = !pane.configuring
    }
    Design.DialogSelect {
        id: workflow
        visible: pane.configuring
        Layout.fillWidth: true
        model: pane.roots
        textRole: "title"
        valueRole: "id"
        Accessible.name: Design.UiText.get("自动重规划原批次")
    }
    Design.DialogSelect {
        id: planner
        visible: pane.configuring
        Layout.fillWidth: true
        model: pane.choices
        textRole: "name"
        valueRole: "id"
        Accessible.name: Design.UiText.get("自动重规划任职")
    }
    Design.DialogSelect {
        id: limit
        visible: pane.configuring
        Layout.fillWidth: true
        model: [
            {
                name: Design.UiText.get("最多一轮"),
                value: 1
            },
            {
                name: Design.UiText.get("最多两轮"),
                value: 2
            },
            {
                name: Design.UiText.get("最多三轮"),
                value: 3
            }
        ]
        textRole: "name"
        valueRole: "value"
        Accessible.name: Design.UiText.get("自动重规划轮数")
    }
    Design.DialogAction {
        visible: pane.configuring
        text: Design.UiText.get("启用自动重规划")
        enabled: pane.runtime && pane.runtime.writable
        onClicked: pane.error = pane.runtime.configureReplanning(workflow.currentValue || "", planner.currentValue || "", limit.currentValue || 1, 1) ? "" : pane.runtime.error
    }
    Design.InterfaceLabel {
        visible: !!pane.error
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        text: Design.UiText.get(pane.error)
        color: Design.Theme.warning
    }
    ListView {
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(contentHeight, 220)
        clip: true
        reuseItems: true
        spacing: 12
        model: pane.policies
        delegate: ColumnLayout {
            id: row
            required property var modelData
            width: ListView.view.width
            spacing: 5
            Design.InterfaceLabel {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Design.Theme.text
                text: ((pane.batches.find(b => b.id === row.modelData.id) || {}).title || row.modelData.id) + " · " + Design.UiText.get(["已暂停", "已启用", "轮数已用尽", "需要人工处理"][row.modelData.state])
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                color: Design.Theme.secondary
                text: Design.UiText.get("已用轮数") + " " + row.modelData.rounds.length + " / " + row.modelData.limit
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                color: Design.Theme.secondary
                text: Design.UiText.get(row.modelData.detail)
            }
            Repeater {
                model: row.modelData.rounds
                delegate: Design.InterfaceLabel {
                    required property var modelData
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: Design.Theme.secondary
                    text: Design.UiText.get(["正在重规划", "新批次待确认", "重规划失败", "结果待核对"][modelData.state]) + " · " + modelData.workflow.slice(0, 8) + " · " + Design.UiText.get(modelData.detail)
                }
            }
            Flow {
                Layout.fillWidth: true
                spacing: 6
                Design.DialogAction {
                    text: Design.UiText.get("暂停自动重规划")
                    Accessible.name: text + " · " + row.modelData.id.slice(0, 8)
                    visible: row.modelData.state === 1
                    onClicked: pane.error = pane.runtime.configureReplanning(row.modelData.id, row.modelData.planner, row.modelData.limit, 0) ? "" : pane.runtime.error
                }
                Design.DialogAction {
                    text: Design.UiText.get("恢复自动重规划")
                    visible: row.modelData.state === 0 && (!row.modelData.rounds.length || row.modelData.rounds[row.modelData.rounds.length - 1].state === 1) && (pane.batches.find(b => b.id === (row.modelData.rounds.length ? row.modelData.rounds[row.modelData.rounds.length - 1].workflow : row.modelData.id)) || {}).control !== 2
                    onClicked: pane.error = pane.runtime.configureReplanning(row.modelData.id, row.modelData.planner, row.modelData.limit, 1) ? "" : pane.runtime.error
                }
            }
        }
    }
}
