pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ListView {
    id: root
    signal selected(string member, string name)
    clip: true
    reuseItems: true
    spacing: 8
    ScrollBar.vertical: ScrollBar {}
    Design.InterfaceLabel {
        anchors.centerIn: parent
        visible: !root.count
        color: Design.Theme.secondary
        text: Design.UiText.get("暂无符合条件的通知")
    }
    delegate: ItemDelegate {
        id: group
        required property var modelData
        width: root.width - 10
        padding: 8
        implicitHeight: Math.max(100, contentItem.implicitHeight + topPadding + bottomPadding)
        readonly property string title: modelData.name || Design.UiText.get("系统与工作区")
        readonly property string actionName: Design.UiText.get("打开通知流") + " · " + title
        Accessible.role: Accessible.Button
        Accessible.name: actionName
        Accessible.onPressAction: clicked()
        activeFocusOnTab: true
        onClicked: root.selected(modelData.id, title)
        background: Rectangle {
            radius: Design.Theme.controlRadius
            color: group.hovered || group.visualFocus ? Design.Theme.hover : "transparent"
        }
        contentItem: RowLayout {
            spacing: 8
            Rectangle {
                Layout.alignment: Qt.AlignTop
                implicitWidth: 24; implicitHeight: 24; radius: 12
                color: Design.Theme.selected
                Design.DefaultAvatar { anchors.fill: parent; visible: !!group.modelData.name; identity: group.title }
                Design.Icon { anchors.centerIn: parent; visible: !group.modelData.name; name: "workspace" }
                Rectangle {
                    anchors.right: parent.right
                    visible: group.modelData.unread > 0
                    width: 6; height: 6; radius: 3; color: Design.Theme.accent
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 4
                RowLayout {
                    Layout.fillWidth: true
                    Design.InterfaceLabel {
                        text: group.title
                        textFormat: Text.PlainText
                        font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium
                        color: Design.Theme.text
                        Layout.minimumWidth: 0
                        elide: Text.ElideRight
                    }
                    Design.InterfaceLabel {
                        visible: group.modelData.pending > 0
                        text: " · " + Design.UiText.get("%1 项待你参与").arg(group.modelData.pending)
                        font.pixelSize: Design.Theme.bodySize
                        color: Design.Theme.accent
                    }
                    Item { Layout.fillWidth: true }
                }
                Design.InterfaceLabel {
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    text: [group.modelData.latest.projectTitle, group.modelData.latest.title].filter(Boolean).join("  ·  ")
                    textFormat: Text.PlainText; elide: Text.ElideRight
                    font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
                }
                Design.InterfaceLabel {
                    Layout.fillWidth: true; elide: Text.ElideRight
                    text: Qt.formatDateTime(new Date(group.modelData.latest.time), "MM-dd hh:mm") + "  ·  " +
                          Design.UiText.get("未读") + " " + group.modelData.unread
                    font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
                }
            }
            Design.Icon { name: "right"; implicitWidth: 14; implicitHeight: 14 }
        }
    }
}
