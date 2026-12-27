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
    // 一句话需求常将标题用作首段，避免重复展示相同内容。
    readonly property bool hasExcerpt: !!summary && summary !== String(entry.name || "").trim()
    implicitHeight: hasExcerpt ? 92 : 68
    component ActivityText: Text {
        font.family: Design.Theme.font
        font.pixelSize: Design.Theme.captionSize
        font.weight: Font.Normal
        color: Design.Theme.secondary
        textFormat: Text.PlainText
        elide: Text.ElideRight
        Layout.minimumWidth: 0
        Layout.preferredHeight: 22
        verticalAlignment: Text.AlignVCenter
    }
    Accessible.name: entry.name + " · v" + entry.revision + " · " + stateLabel + " " + stamp
    background: Rectangle {
        Design.HoverTint on color {}
        radius: Design.Theme.controlRadius
        color: root.down ? Design.Theme.selected : root.hovered ? Design.Theme.hover : Qt.alpha(Design.Theme.hover, 0)
        border.width: root.visualFocus ? 1 : 0
        border.color: Design.Theme.accent
    }
    contentItem: RowLayout {
        spacing: 10
        // 需求行进入会话，与打开附件的文件图标区分。
        Rectangle {
            Layout.alignment: Qt.AlignTop
            Layout.preferredWidth: 24
            Layout.preferredHeight: 24
            Layout.topMargin: -1
            radius: 7
            color: Design.Theme.selected
            Design.Icon {
                anchors.centerIn: parent
                name: "chat"
                color: Design.Theme.accent
            }
        }
        ColumnLayout {
            Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 2
            RowLayout {
                Layout.fillWidth: true
                ActivityText {
                    Layout.fillWidth: true
                    text: Design.UiText.get("项目需求") + "   ·   v" + root.entry.revision
                        + (root.taskCount < 0 ? "" : "   ·   " + root.taskCount + " " + Design.UiText.get("任务"))
                }
                ActivityText { visible: root.width > 410; text: root.stamp }
            }
            RowLayout {
                Layout.fillWidth: true
                ActivityText {
                    Layout.fillWidth: true
                    text: root.entry.name
                    font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium; color: Design.Theme.text
                }
                ActivityText { text: root.stateLabel }
            }
            ActivityText {
                Layout.fillWidth: true; Layout.topMargin: 2
                visible: root.hasExcerpt
                text: root.summary; font.pixelSize: Design.Theme.bodySize
            }
        }
    }
}
