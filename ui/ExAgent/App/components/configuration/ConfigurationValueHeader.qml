pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 字段恢复只修改调用方草稿；项目移除覆盖与全局恢复默认分开表达。
RowLayout {
    id: row
    required property string title
    property string detail
    property string source
    property bool projectScope: false
    property bool canReset: false
    signal resetRequested()
    spacing: 8
    ColumnLayout {
        Layout.fillWidth: true
        spacing: 3
        Label { Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get(row.title) + (row.detail ? " · " + row.detail : "") }
        Label { Layout.fillWidth: true; visible: !!row.source; wrapMode: Text.Wrap; color: Design.Theme.secondary; text: Design.UiText.get(row.source) }
    }
    Design.DialogAction {
        text: Design.UiText.get(row.projectScope ? "使用全局值" : "恢复默认值")
        enabled: row.canReset
        Accessible.name: Design.UiText.get(row.title) + " · " + text
        onClicked: row.resetRequested()
    }
}
