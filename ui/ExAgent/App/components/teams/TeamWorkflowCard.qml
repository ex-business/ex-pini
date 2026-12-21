pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "TeamWorkflowPresentation.js" as Presentation

ColumnLayout {
    id: card
    required property var record
    required property var runtime
    signal recoveryRequested(string workflow)
    signal inspectRequested(string workflow)
    signal cancelRequested(string workflow)
    signal actionFailed(string reason)
    spacing: 6
    Design.InterfaceLabel {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        text: card.record.title + " · " + Design.UiText.get(Presentation.state(card.record.state))
        color: Design.Theme.text
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        text: Design.UiText.get("已完成") + " " + card.record.complete + " / " + card.record.total + " · " + Design.UiText.get("等待审查决定") + " " + card.record.review + " · " + Design.UiText.get("审查返工") + " " + card.record.rework
        color: Design.Theme.secondary
    }
    Flow {
        Layout.fillWidth: true
        spacing: 6
        Design.DialogAction {
            text: Design.UiText.get("查看批次")
            Accessible.name: text + " · " + card.record.id.slice(0, 8)
            onClicked: card.inspectRequested(card.record.id)
        }
        Design.DialogAction {
            visible: card.record.pending === card.record.total && card.record.control === 0
            text: Design.UiText.get("确认整个批次")
            Accessible.name: text + " · " + card.record.id.slice(0, 8)
            primary: true
            enabled: card.runtime && card.runtime.writable
            onClicked: if (!card.runtime.approvePlan(card.record.id))
                card.actionFailed(card.runtime.error)
        }
        Design.DialogAction {
            visible: card.record.control === 0 && card.record.manageable === 1
            text: Design.UiText.get("暂停批次")
            Accessible.name: text + " · " + card.record.id.slice(0, 8)
            enabled: card.runtime && card.runtime.writable
            onClicked: if (!card.runtime.workflowAction(card.record.id, 1))
                card.actionFailed(card.runtime.error)
        }
        Design.DialogAction {
            visible: card.record.graphRecovery === 1
            text: Design.UiText.get("核对执行")
            Accessible.name: text + " · " + card.record.id.slice(0, 8)
            onClicked: card.recoveryRequested(card.record.id)
        }
        Design.DialogAction {
            visible: card.record.control === 1 && card.record.graphRecovery !== 1
            text: Design.UiText.get("恢复批次")
            Accessible.name: text + " · " + card.record.id.slice(0, 8)
            enabled: card.runtime && card.runtime.writable
            onClicked: if (!card.runtime.workflowAction(card.record.id, 2))
                card.actionFailed(card.runtime.error)
        }
        Design.DialogAction {
            visible: card.record.graphRecovery !== 1 && card.record.control !== 2 && card.record.manageable === 1
            text: Design.UiText.get("取消批次")
            Accessible.name: text + " · " + card.record.id.slice(0, 8)
            enabled: card.runtime && card.runtime.writable
            onClicked: card.cancelRequested(card.record.id)
        }
    }
}
