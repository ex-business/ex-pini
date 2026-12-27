pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

Design.BlockRendererContent {
    id: root
    property bool runningNotice: false
    property Design.ProsePreparation preparation: null
    layoutReady: Boolean(content.item) && (root.block.contentMode === 2 || markdownItem && markdownItem.layoutReady)
    readonly property var markdownItem: content.item
    implicitHeight: (content.item as Item)?.implicitHeight ?? 24
    Loader {
        id: content
        width: parent.width
        // 工具记录的选区使用原文偏移，动态文本保持纯文本展示，不能悄悄吞掉Markdown字符。
        sourceComponent: root.block.contentMode === 2 ? plain : markdown
    }
    Component {
        id: plain
        Design.CodeBlock {
            width: root.width
            code: root.block.text || ""
            language: "text"
            sourceBlock: root.block; detached: root.detached
            controller: root.controller
            threadSession: root.controller.currentSessionId
            messageId: root.messageId; blockIndex: root.blockIndex; outerWheel: root.outerWheel
        }
    }
    Component {
        id: markdown
        Design.MarkdownText {
            runningNotice: root.runningNotice
            // 与后台测量使用相同字号，避免长段落换行后滚动锚点偏移。
            proseSize: root.preparation?.font.pixelSize ?? Design.Theme.bodySize
            preparation: root.preparation
            pooled: root.pooled
            width: root.width
            block: root.block; messageId: root.messageId; blockIndex: root.blockIndex
            selectionManager: root.outerWheel ? root.outerWheel.selectionManager : null
            selectionView: root.outerWheel ? root.outerWheel.view : null
            renderPolicy: root.outerWheel && root.outerWheel.view ? root.outerWheel.view.renderPolicy : null
            onLinkActivated: (link) => root.linkActivated(link)
        }
    }
}
