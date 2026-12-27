pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ExAgent.App as Design

Rectangle {
    id: header
    required property var group
    required property string messageId
    property var selectionManager: null
    signal toggleRequested()
    // 工具组在独立的浅色条中汇总，异常状态仍用文字和图标区分。
    implicitHeight: bar.implicitHeight + 6
    radius: 9
    color: Qt.tint(Design.Theme.background, Qt.alpha(Number(group.status) === 2 ? Design.Theme.danger : Design.Theme.secondary, 0.075))
    RowLayout {
        id: bar
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 4
        spacing: 9
        Design.Icon { name: "activity"; implicitWidth: 15; implicitHeight: 15; color: Number(header.group.status) === 2 ? Design.Theme.danger : Design.Theme.muted }
        Design.SelectableText {
            id: summaryLabel
            Layout.fillWidth: true; Layout.minimumWidth: 0
            wrapMode: TextEdit.Wrap
            text: header.group.summary || "工具操作"
            textFormat: TextEdit.PlainText
            font.family: Design.Theme.font; font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium
            color: Design.Theme.secondary
            messageId: header.messageId; blockIndex: 0; selectionManager: header.visible ? header.selectionManager : null
            onTapped: header.toggleRequested()
            Design.ExecutionIndicator {
                anchors.fill: parent
                label: summaryLabel
                running: Number(header.group.status) === 1
            }
        }
        Design.IconButton {
            iconName: Number(header.group.expansion) === 2 ? "right" : "down"
            tooltip: Number(header.group.expansion) === 2 ? "展开工具记录" : "收起工具记录"
            implicitWidth: 32; implicitHeight: 32
            onClicked: header.toggleRequested()
        }
    }
}
