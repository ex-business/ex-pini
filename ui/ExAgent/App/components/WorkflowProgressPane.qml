pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 阶段来自既有数字契约，不为对齐示意稿合并或省略实际执行阶段。
ColumnLayout {
    id: root
    property var records: []
    property string approvalHint: Design.UiText.get("审批通过后，后续步骤才会执行。")
    property string selectedId: ""
    signal recordRequested(var record)
    spacing: 16
    RowLayout {
        Layout.fillWidth: true
        Label {
            text: Design.UiText.get("流程进度")
            font.pixelSize: 14
            font.weight: Font.Medium
            color: Design.Theme.text
            Layout.fillWidth: true
        }
        Label {
            text: root.records.filter(r => r.state === 4 || r.gate === 3).length + " / " + root.records.length
            color: Design.Theme.secondary
            font.pixelSize: 12
        }
    }
    Label {
        text: root.approvalHint
        font.pixelSize: 12
        color: Design.Theme.secondary
        Layout.fillWidth: true
        wrapMode: Text.Wrap
    }
    ListView {
        id: list
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        reuseItems: true
        spacing: 8
        model: root.records
        ScrollBar.vertical: ScrollBar {}
        delegate: AbstractButton {
            id: row
            required property var modelData
            required property int index
            width: list.width
            implicitHeight: 96
            text: modelData.title
            Accessible.name: text + " · " + Design.UiText.get(modelData.status || "")
            hoverEnabled: true
            onClicked: root.recordRequested(modelData)
            background: Rectangle {
                radius: 6
                color: root.selectedId === row.modelData.id ? Design.Theme.selected : row.hovered ? Design.Theme.hover : "transparent"
                border.color: row.visualFocus ? Design.Theme.accent : "transparent"
            }
            contentItem: ColumnLayout {
                spacing: 8
                RowLayout {
                    Layout.fillWidth: true
                    Rectangle {
                        Layout.preferredWidth: 6
                        Layout.preferredHeight: 6
                        radius: 3
                        color: row.modelData.running ? Design.Theme.accent : row.modelData.failed ? Design.Theme.danger : row.modelData.state === 4 ? Design.Theme.secondary : Design.Theme.muted
                    }
                    Label {
                        Layout.fillWidth: true
                        text: (row.index + 1) + ". " + row.modelData.title
                        font.pixelSize: 13
                        color: Design.Theme.text
                        elide: Text.ElideRight
                    }
                }
                Label {
                    Layout.fillWidth: true
                    text: row.modelData.employee || ""
                    color: Design.Theme.secondary
                    font.pixelSize: 12
                    elide: Text.ElideRight
                }
                Label {
                    Layout.fillWidth: true
                    text: Design.UiText.get(row.modelData.status || "")
                    color: row.modelData.attention ? Design.Theme.warning : row.modelData.failed ? Design.Theme.danger : Design.Theme.secondary
                    font.pixelSize: 12
                }
            }
            padding: 12
        }
    }
}
