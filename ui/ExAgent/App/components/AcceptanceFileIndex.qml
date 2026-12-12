pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 文件索引固定到打开时的验收请求，查看其他报告版本不更换本轮交付包。
ColumnLayout {
    id: root
    required property var controller
    required property var entry
    property var items: []
    signal fileRequested(var item)
    signal closeRequested()
    spacing: 12
    Component.onCompleted: items = controller.teamRuntime.acceptanceFiles(entry.request)
    RowLayout {
        Layout.fillWidth: true
        Label {
            Layout.fillWidth: true
            text: Design.UiText.get("交付文件索引")
            color: Design.Theme.text; font.pixelSize: 14; font.weight: Font.Medium
        }
        Design.DialogAction { quiet: true; text: Design.UiText.get("关闭"); onClicked: root.closeRequested() }
    }
    Label {
        visible: !root.items.length
        text: Design.UiText.get("此节点尚无交付文件")
        color: Design.Theme.secondary
    }
    ListView {
        id: files
        Layout.fillWidth: true; Layout.fillHeight: true
        clip: true
        model: root.items
        ScrollBar.vertical: ScrollBar {}
        delegate: Design.ConversationRelatedItem {
            required property var modelData
            width: files.width
            text: modelData.file
            caption: [modelData.title, Design.UiText.get(({validation: "测试验证", development: "开发实现"})[modelData.stage] || "节点成果"),
                      Design.UiText.format("第 %1 轮", [root.entry.round])].join(" · ")
            onClicked: root.fileRequested(modelData)
        }
    }
}
