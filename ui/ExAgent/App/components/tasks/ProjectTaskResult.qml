pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
import "NodeDocumentPresentation.js" as Presentation

// 复用工作区的后台 Markdown 准备与聊天正文/代码组件，不另造富文本引擎。
ColumnLayout {
    id: result
    required property var controller
    property string source: ""
    property string identity: ""
    property string threadArtifact: ""
    property string threadSession: ""
    property string selectedText: ""
    property int selectedBlock: -1
    // 同一文档宽度变化时模型会暂留旧结果，定位必须等待本轮输入完成。
    property bool awaitingPreparation: true
    readonly property bool layoutReady: !source || (!awaitingPreparation && (prepared.state === WorkspaceMarkdownModel.Ready || prepared.state === WorkspaceMarkdownModel.Failed))
    readonly property var headings: {
        if (!layoutReady) return []
        const entries = []
        for (const block of prepared.blocks)
            for (const anchor of (block.anchors || []))
                entries.push({ name: anchor.name, title: anchor.title || anchor.name, level: anchor.level || 1 })
        return entries
    }
    // 仅显式目录跳转时刷新排版，返回真实字形位置，不按文档长度估算滚动距离。
    function headingLocation(name) {
        if (!layoutReady || prepared.state !== WorkspaceMarkdownModel.Ready) return null
        result.ensurePolished()
        for (let i = 0; i < sections.count; ++i) {
            const slot = sections.itemAt(i) as Loader
            if (slot?.item && typeof slot.item.prepareSourceLayout === "function") slot.item.prepareSourceLayout()
        }
        result.ensurePolished()
        for (let i = 0; i < sections.count; ++i) {
            const slot = sections.itemAt(i) as Loader
            const anchor = (slot?.blockData.anchors || []).find(a => a.name === name)
            if (anchor && slot.item && typeof slot.item.textRectangle === "function")
                return { item: slot.item, y: slot.item.textRectangle(anchor.position).y }
        }
        return null
    }
    signal textSelected(string text)
    signal headingRequested(string name)
    onSourceChanged: clearSelection()
    onIdentityChanged: clearSelection()
    // 文档中的代码和正文只允许引用当前块，先切换归属再清除旧选区，避免清除事件覆盖新内容。
    function updateSelection(index, text) {
        if (!text.length) {
            if (selectedBlock === index) selectedText = ""
            return
        }
        if (selectedBlock !== index) {
            const previousLoader = sections.itemAt(selectedBlock) as Loader
            const previous = previousLoader?.item
            selectedBlock = index
            if (previous && typeof previous.clearSelection === "function") previous.clearSelection()
        }
        selectedText = text
        textSelected(text)
    }
    function clearSelection() {
        selectedBlock = -1
        selectedText = ""
        if (!sections) return
        for (let i = 0; i < sections.count; ++i) {
            const loader = sections.itemAt(i) as Loader
            const paragraph = loader?.item
            if (paragraph && typeof paragraph.clearSelection === "function") paragraph.clearSelection()
        }
    }
    WorkspaceMarkdownModel {
        id: prepared
        source: Presentation.format(result.source, text => Design.UiText.get(text))
        active: result.visible && !!result.source
        filePath: "task-result:" + result.identity
        rootPath: ""
        dark: Design.Theme.dark
        previewWidth: Math.max(16, result.width)
        onInputChanged: result.awaitingPreparation = true
        onStateChanged: if (state === WorkspaceMarkdownModel.Ready || state === WorkspaceMarkdownModel.Failed) result.awaitingPreparation = false
        onBlocksChanged: result.clearSelection()
    }
    spacing: 14
    Label { visible: !result.source; text: Design.UiText.get("暂无任务结果"); color: Design.Theme.secondary }
    Label { visible: !!prepared.error; textFormat: Text.PlainText; text: Design.UiText.error(prepared.error); wrapMode: Text.Wrap; Layout.fillWidth: true; color: Design.Theme.warning }
    Design.StreamBlockRepeater {
        id: sections
        slotCount: prepared.blocks.length
        delegate: Loader {
            id: slot
            readonly property var blockData: prepared.blocks[index] || ({text: "", language: ""})
            required property int index
            Layout.fillWidth: true
            sourceComponent: blockData.kind === 1 ? code : prose
            Component {
                id: code
                Design.CodeBlock {
                    code: slot.blockData.text
                    language: slot.blockData.language
                    controller: result.controller
                    threadArtifact: result.threadArtifact
                    threadSession: result.threadSession
                    messageId: result.identity
                    blockIndex: slot.index
                    maximumCodeHeight: 320
                    // 等长选区换行时长度不变，需直接跟随模型的选中文字。
                    readonly property string quotedSelection: selectedContent()
                    onQuotedSelectionChanged: result.updateSelection(slot.index, quotedSelection)
                }
            }
            Component {
                id: prose
                Design.MarkdownText {
                    id: paragraph
                    block: slot.blockData; messageId: result.identity; blockIndex: slot.index
                    suppliedPresentation: slot.blockData
                    preparation: Design.ProsePreparation { slot: paragraph; source: "" }
                    onSelectionChanged: text => result.updateSelection(slot.index, text)
                    // 结果不提供文件系统根目录，链接不能借此打开任意本机路径。
                    onLinkActivated: link => {
                        if (/^https?:\/\//i.test(link)) Qt.openUrlExternally(link)
                        else if (link.startsWith("#")) {
                            // 页内链接只交给当前阅读器定位，不将相对路径升级为文件访问。
                            try { result.headingRequested(decodeURIComponent(link.slice(1))) }
                            catch (_) { /* 无效转义保留原文，不跳转到猜测的目标。 */ }
                        }
                    }
                }
            }
        }
    }
}
