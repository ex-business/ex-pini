pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "MessageFlowPresentation.js" as Presentation

// 消息仍保留在原时间线中；折叠只影响阅读，复制始终取完整原文。
ColumnLayout {
    id: root
    required property var controller
    property string source: ""
    property string identity: ""
    property bool raw: false
    property bool showActions: true
    property bool collapsible: true
    property var opened: ({})
    readonly property var sections: Presentation.sections(Presentation.message(source, text => Design.UiText.get(text)))
    onIdentityChanged: opened = ({})
    function toggle(index) {
        const next = Object.assign({}, opened);
        next[index] = !next[index]; opened = next;
    }
    spacing: 12
    RowLayout {
        visible: root.showActions && (root.source.length > 1600 || root.sections.length > 1)
        Layout.fillWidth: true
        Item { Layout.fillWidth: true }
        Design.DialogAction { quiet: true; text: Design.UiText.get(root.raw ? "排版阅读" : "查看原文"); onClicked: root.raw = !root.raw }
        Design.IconButton { iconName: "copy"; tooltip: Design.UiText.get("复制完整消息"); onClicked: root.controller.copyText(root.source) }
    }
    TextArea {
        visible: root.raw
        Layout.fillWidth: true
        text: root.source; readOnly: true; selectByMouse: true
        textFormat: TextEdit.PlainText; wrapMode: TextEdit.Wrap
        color: Design.Theme.text; font.family: Design.Theme.monoFont
        background: Rectangle { color: Design.Theme.surface; radius: Design.Theme.controlRadius }
    }
    Repeater {
        model: root.raw ? [] : root.sections
        delegate: ColumnLayout {
            id: part
            required property var modelData
            required property int index
            readonly property bool longBody: root.collapsible && modelData.body.length > 1600
            readonly property bool expanded: !longBody || !!root.opened[index]
            Layout.fillWidth: true
            spacing: 10
            // 标题同样进入可选择文本路径，不能因结构化排版丢失拖选复制能力。
            Design.SelectableText {
                visible: !!part.modelData.title
                Layout.fillWidth: true
                text: part.modelData.title; textFormat: TextEdit.PlainText; wrapMode: TextEdit.Wrap
                color: Design.Theme.text; font.pixelSize: 14; font.weight: Font.Medium
            }
            Design.InterfaceLabel {
                visible: !part.expanded
                Layout.fillWidth: true
                text: part.modelData.body.slice(0, 240).trim() + "…"
                textFormat: Text.PlainText; wrapMode: Text.Wrap; maximumLineCount: 4; elide: Text.ElideRight
                color: Design.Theme.secondary
            }
            // 收起时不创建富文本对象，避免隐藏的长代码仍参与排版。
            Loader {
                Layout.fillWidth: true
                id: sectionBody
                Design.DisclosureEntrance { surface: sectionBody; contentKey: root.identity; expanded: part.expanded; contentReady: sectionBody.status === Loader.Ready }
                active: part.expanded && !!part.modelData.body.trim()
                sourceComponent: Component {
                    Design.ProjectTaskResult {
                        controller: root.controller
                        source: Presentation.readable(part.modelData.body)
                        identity: root.identity + ":section:" + part.index
                    }
                }
            }
            Design.DialogAction {
                visible: part.longBody
                quiet: true
                text: Design.UiText.get(part.expanded ? "收起内容" : "展开完整内容")
                onClicked: root.toggle(part.index)
            }
        }
    }
}
