pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 动态只展示项目已有的版本信息，不伪造员工发言，也不写入聊天历史。
AbstractButton {
    id: root
    required property var entry
    property int taskCount: -1
    readonly property string stateLabel: Design.UiText.get(entry.flowState >= 0
        ? ["流程草稿","执行中","已暂停","已取消","已完成","已阻塞"][entry.flowState]
        : ["草稿","待审核","已确认","已验收"][entry.state])
    readonly property string summary: String(entry.description || "").trim().split("\n",1)[0]
    readonly property string stamp: entry.createdAt ? Qt.formatDateTime(new Date(entry.createdAt), "yyyy-MM-dd hh:mm") : ""
    hoverEnabled: true
    padding: 10
    implicitHeight: contentItem.implicitHeight + topPadding + bottomPadding
    Accessible.name: entry.name + " · v" + entry.revision + " · " + stateLabel + " " + stamp
    background: Rectangle {
        radius: Design.Theme.controlRadius
        color: root.hovered ? Design.Theme.hover : "transparent"
        border.width: root.visualFocus ? 1 : 0
        border.color: Design.Theme.accent
    }
    contentItem: RowLayout {
        spacing: 10
        Design.Icon { name: "file"; implicitWidth: 18; implicitHeight: 18; Layout.alignment: Qt.AlignTop }
        ColumnLayout {
            Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 6
            RowLayout {
                Layout.fillWidth: true
                Label {
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    text: Design.UiText.get("项目需求") + "   ·   v" + root.entry.revision
                        + (root.taskCount < 0 ? "" : "   ·   " + root.taskCount + " " + Design.UiText.get("任务"))
                    elide: Text.ElideRight; font.pixelSize: 12; color: Design.Theme.secondary
                }
                Label { visible: root.width > 410; text: root.stamp; font.pixelSize: 12; color: Design.Theme.secondary }
            }
            RowLayout {
                Layout.fillWidth: true
                Label {
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    text: root.entry.name; textFormat: Text.PlainText; elide: Text.ElideRight
                    font.pixelSize: 14; font.weight: Font.Medium; color: Design.Theme.text
                }
                Label { text: root.stateLabel; color: Design.Theme.secondary; font.pixelSize: 12 }
            }
            Label {
                Layout.fillWidth: true; Layout.minimumWidth: 0; visible: !!text
                text: root.summary; textFormat: Text.PlainText; elide: Text.ElideRight
                font.pixelSize: 13; color: Design.Theme.secondary
            }
        }
    }
}
