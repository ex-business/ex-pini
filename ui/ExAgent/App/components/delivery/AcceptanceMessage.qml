pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "AcceptancePresentation.js" as Presentation

// 每轮验收只有一条汇总，始终位于人工参与提示之前，回复仍由原聊天列表承载。
ColumnLayout {
    id: root
    required property var controller
    required property var request
    signal readingRequested(bool files)
    signal deliveryRequested(string workflow)
    readonly property var deliveries: request.deliveries || []
    readonly property string identity: request.id || ""
    readonly property string status: Presentation.status(request, key => Design.UiText.get(key))
    onIdentityChanged: if (summary) summary.checked = false
    spacing: 8

    Design.EmployeeIdentity {
        Layout.fillWidth: true
        inlineRole: true
        name: root.request.employee || Design.UiText.get("整体验收")
        position: root.request.employee ? Design.UiText.get("整体验收") : ""
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        text: Design.UiText.format("本轮汇总 %1 项交付，请结合验收报告核对整体结果。", [root.deliveries.length])
        textFormat: Text.PlainText
        font.pixelSize: Design.Theme.bodySize
        wrapMode: Text.Wrap
        color: Design.Theme.text
    }
    AbstractButton {
        id: summary
        onPressedChanged: if (!pressed) deliveryMotion.arm()
        Layout.fillWidth: true
        implicitHeight: names.visible && width < 400 ? 54 : 40
        horizontalPadding: 0
        checkable: true
        activeFocusOnTab: true
        hoverEnabled: true
        text: Design.UiText.get("任务交付汇总")
        Accessible.name: text + " · " + names.text
        background: Rectangle {
            radius: Design.Theme.messageRadius
            color: summary.hovered ? Design.Theme.hover : "transparent"
            border.color: summary.visualFocus ? Design.Theme.accent : "transparent"
        }
        contentItem: RowLayout {
            spacing: 8
            Design.Icon {
                name: "right"; rotation: summary.checked ? 90 : 0
                Design.DisclosureRotation on rotation {}
            }
            GridLayout {
                Layout.fillWidth: true
                columns: summary.width < 400 ? 1 : 2
                rowSpacing: 2
                columnSpacing: 12
                Design.InterfaceLabel { text: summary.text; color: Design.Theme.text; font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium }
                Design.InterfaceLabel {
                    id: names
                    visible: !!text
                    Layout.fillWidth: true
                    text: root.deliveries.map(item => item.title).join(" · ")
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Design.Theme.secondary
                    font.pixelSize: Design.Theme.captionSize
                }
            }
        }
    }
    Item {
        Layout.fillWidth: true
        implicitHeight: summary.checked ? deliveryList.implicitHeight : 0
        visible: implicitHeight > 0
        clip: true
        Design.DisclosureHeight on implicitHeight { id: deliveryMotion; manual: true }
        ColumnLayout {
            id: deliveryList
            width: parent.width
            spacing: 4
            Repeater {
                model: summary.checked || deliveryMotion.running ? root.deliveries : []
                delegate: Design.ConversationRelatedItem {
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.leftMargin: 20
                    enabled: summary.checked
                    text: modelData.title
                    caption: Presentation.delivery(modelData, key => Design.UiText.get(key))
                    onClicked: root.deliveryRequested(modelData.workflow)
                }
            }
        }
    }
    Design.ConversationDocumentCard {
        Layout.fillWidth: true
        featured: true
        text: Design.UiText.get("整体验收报告")
        enabled: !!root.request.report
        subtitle: ["v" + root.request.revision, Design.UiText.format("第 %1 轮", [root.request.round]), root.request.state === 4 ? "" : root.status].filter(Boolean).join(" · ")
        onClicked: root.readingRequested(false)
    }
    Design.ConversationDocumentCard {
        Layout.fillWidth: true
        iconName: "folder"
        text: Design.UiText.get("交付文件索引")
        subtitle: Design.UiText.get("文件、来源会话与固定版本")
        onClicked: root.readingRequested(true)
    }
}
