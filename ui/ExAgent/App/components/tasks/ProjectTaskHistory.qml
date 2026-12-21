pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 错误和执行历史只归属于当前任务，展开详情不会触发重试或重放。
ColumnLayout {
    id: history
    required property var record
    required property var runtime
    signal inspectRequested(string workflow)
    property bool errorsExpanded: false
    property bool attemptsExpanded: false
    property int section: 0
    readonly property string taskIdentity: record.logicalId || record.id || ""
    onTaskIdentityChanged: { errorsExpanded = false; attemptsExpanded = false }
    spacing: 8
    Design.DialogAction {
        visible: history.section === 0 && (history.record.errors || []).length > 0
        text: Design.UiText.get("错误记录") + " · " + (history.record.errors || []).length
        onClicked: history.errorsExpanded = !history.errorsExpanded
    }
    Repeater {
        model: history.section === 1 || history.errorsExpanded ? history.record.errors || [] : []
        delegate: ColumnLayout {
            id: errorRow
            required property var modelData
            readonly property var errorInfo: history.runtime ? history.runtime.taskError(modelData.id) : ({})
            Layout.fillWidth: true; spacing: 6
            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; text: errorRow.modelData.role + " · " + errorRow.modelData.createdAt; color: Design.Theme.warning }
            ScrollView {
                Layout.fillWidth: true; Layout.preferredHeight: 100; contentWidth: availableWidth; clip: true
                TextArea { readOnly: true; selectByMouse: true; wrapMode: TextEdit.Wrap; textFormat: TextEdit.PlainText; text: errorRow.errorInfo.detail || errorRow.modelData.result || ""; color: Design.Theme.text; background: Rectangle { radius: Design.Theme.controlRadius; color: Design.Theme.surface } }
            }
        }
    }
    Design.DialogAction {
        visible: history.section === 0 && (history.record.attempts || []).length > 1
        text: Design.UiText.get("执行历史") + " · " + (history.record.attempts || []).length
        onClicked: history.attemptsExpanded = !history.attemptsExpanded
    }
    Repeater {
        model: history.section === 2 || history.attemptsExpanded ? history.record.attempts || [] : []
        delegate: Design.DialogAction {
            required property var modelData
            text: modelData.createdAt + " · " + modelData.id.slice(0,8)
            onClicked: history.inspectRequested(modelData.id)
        }
    }
}
