pragma ComponentBehavior: Bound
import QtQuick
import "FlowFormats.js" as Formats
import "EvidenceReceipt.js" as Evidence
import "BlockGeometry.js" as Geometry
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

Item {
    id: root
    readonly property int codeFontSize: { const revision=ChatConfiguration.revision; return ChatConfiguration.snapshot("").effective.codeFontSize || 13 }
    property bool runningNotice: false
    required property var block
    required property QtObject controller
    property string messageId: ""
    property int blockIndex: 0
    property var outerWheel: null
    property bool detached: false
    property bool pooled: false
    // 方案由结构化卡片呈现，保留原始槽位索引但不创建隐藏代码的渲染器。
    property bool suppressed:false
    visible:!suppressed
    signal linkActivated(string link)
    readonly property int originalKind: Number(block.rendererKind ?? (block.kind === 1 ? 2 : 1))
    // 仅对完整的静态消息选择插件，不因流式增量反复切换展示方式。
    readonly property string format: Number(block.contentMode) === 2 || block.shell || runningNotice ? ""
        : originalKind === 1 ? Formats.formatOf(block.text || "", "")
        : originalKind === 2 ? Formats.formatOf("", block.language || block.data?.language || "") : ""
    readonly property int rendererKind: (originalKind === 5 || originalKind === 6) && Design.BlockRendererRegistry.messageKind("Image") !== 5
        ? 0 : format ? Design.BlockRendererRegistry.messageKind(format) : originalKind
    // 流式片段、终端命令和不支持的插件仍走原路径。只对完整 JSON 使用只读消息视图。
    readonly property var formattedMessage: rendererKind === 2 && format === "JSON" && !suppressed ?
        Evidence.presentation(block.text || "") : null
    readonly property var displayBlock: formattedMessage ? Object.assign({},block,{formattedMessage}) : Formats.displayBlock(block, format)
    readonly property bool supported: rendererKind >= 1 && rendererKind <= 7 && renderer.status !== Loader.Error
    readonly property bool formatHeader: format === "Markdown" || format === "JSON"
    readonly property string blockId: block.blockId || ""
    readonly property var viewState: {
        const version = controller.blockViews.revision
        return controller.blockViews.state(root.blockId)
    }
    readonly property bool layoutReady: !showContent || !supported || renderer.status === Loader.Ready && Boolean((renderer.item as Design.BlockRendererContent)?.layoutReady)
    // 诊断分别观察槽位和已绑定到当前消息的渲染器；回收对象的旧内容不计入。
    function hasCurrentRenderer(): bool {
        const item = renderer.item as Design.BlockRendererContent
        return !supported || (renderer.status === Loader.Ready && item && item.messageId === messageId
                && item.blockIndex === blockIndex && (item.block.blockId || "") === blockId)
    }
    readonly property bool mediaContent: rendererKind === 5 || rendererKind === 6
    // 独立窗口只是同一块的另一种视图，所有聊天预览均保留原位，不卸载正文。
    readonly property bool showContent: !suppressed && (detached || (viewState.visibility === BlockViewRegistry.Visible && viewState.expansion === BlockViewRegistry.Expanded))
    property bool disclosureActive: false
    property bool retainedCode: false
    readonly property int retainedCodeLimit: 64 * 1024
    readonly property bool cacheableCode: rendererKind === 2 && Number(block.contentMode) !== 2 && (block.text || "").length <= retainedCodeLimit
    onCacheableCodeChanged: if (!cacheableCode) retainedCode = false
    Component.onCompleted: Design.PerformanceTrace.contentPhase(root, 3, 1)
    onBlockIdChanged: {
        Design.PerformanceTrace.contentPhase(root, 3, 5)
        retainedCode = false
        disclosureActive = false
        disclosureReset.stop()
        // 列表复用时按消息身份重建缓存归属，不能把前一条消息的呈现当成新消息缓存。
        Qt.callLater(root.rememberCodeRenderer)
    }
    // 方法归属槽位；回收并销毁槽位时，延迟调用随对象失效。
    function rememberCodeRenderer() {
        if (showContent && renderer.status === Loader.Ready) retainedCode = cacheableCode
    }
    onShowContentChanged: { if (height > 0) { disclosureActive = true; disclosureReset.restart() } }
    Timer { id: disclosureReset; interval: 16; onTriggered: { if (blockDisclosure.running) restart(); else root.disclosureActive = false } }
    implicitHeight: suppressed?0:contentLayout.implicitHeight
    clip: true
    Design.DisclosureHeight on implicitHeight { id: blockDisclosure; allowed: root.disclosureActive && !(root.outerWheel && root.outerWheel.animating) }
    readonly property bool staticCode: !formattedMessage && rendererKind === 2 && Number(block.contentMode) !== 2 && showContent && !detached
    // 在异步渲染器开始实例化前启动静态正文排版，动态块和收起的块不占用排版任务。
    Loader {
        id: proseJob
        active: root.rendererKind === 1 && Number(root.block.contentMode) !== 2 && root.showContent
        sourceComponent: Design.ProsePreparation {
            // 仅调整会话正文的排版字号，文件预览与代码沿用各自设置。
            font.pixelSize: Design.Theme.bodySize
            presentationId: JSON.stringify([root.messageId, root.blockIndex])
            slot: root
            source: root.block.text || ""
            pooled: root.pooled
            policy: root.outerWheel?.view?.renderPolicy ?? null
        }
    }
    HoverHandler { id: blockHover }
    Design.BlockHeader {
        id: blockHeader
        anchors.top: parent.top
        width: parent.width
        z: 4
        visible: root.supported && root.blockId.length > 0 && (root.formatHeader || root.detached || root.rendererKind !== 1 && !root.mediaContent || !root.showContent)
        format: root.formattedMessage ? root.formattedMessage.heading : root.formatHeader ? root.format : ""
        compact: root.staticCode && !root.formatHeader
        hovered: blockHover.hovered
        outerWheel: root.outerWheel
        block: root.block; viewState: root.viewState; controller: root.controller; detached: root.detached
    }
    ColumnLayout {
        id: contentLayout
        width: parent.width
        spacing: root.staticCode ? 0 : 5
    Item {
        // 头部始终由固定槽位预留空间；不重挂父对象，避免展开/开窗后布局顺序改变。
        Layout.fillWidth: true
        implicitHeight: blockHeader.compact ? 0 : blockHeader.implicitHeight
        visible: blockHeader.visible
    }
    Button {
        visible: !root.showContent && root.viewState.visibility === BlockViewRegistry.Hidden
        text: "内容已关闭 · 重新打开"
        onClicked: root.controller.blockViews.reopen(root.blockId)
    }
    Label { visible: !root.showContent && root.viewState.placement === BlockViewRegistry.Windowed; text: "内容已在独立窗口打开"; color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize }
    Item {
        Layout.fillWidth: true
        // 异步加载器尚未绑定到本块时，静态代码按真实行数占位，正文优先使用同宽缓存。
        readonly property var content: renderer.item as Design.BlockRendererContent
        Layout.preferredHeight: {
            if (!root.showContent) return 0
            if (renderer.status === Loader.Error) return fallback.implicitHeight
            if (root.staticCode && root.displayBlock.codeLineCount !== undefined)
                return Geometry.codeHeight(root.displayBlock.codeLineCount, Geometry.inlineCodeLimit, root.codeFontSize)
            if (content && content.messageId === root.messageId && content.blockIndex === root.blockIndex && (content.block.blockId || "") === root.blockId && content.implicitHeight > 0) return content.implicitHeight
            if (root.rendererKind === 1 && Number(root.block.contentMode) !== 2) {
                const key = root.messageId + ':' + (root.blockId || root.blockIndex)
                const policy = root.outerWheel?.view?.renderPolicy
                return policy?.heightFor(key, root.width) || Geometry.estimatedProse(root.block.text || "", root.width)
            }
            return content?.implicitHeight ?? 24
        }
        Loader {
            id: renderer
            width: parent.width
            height: (item as Item)?.implicitHeight ?? 24
            // 只保留当前delegate中的静态代码；关闭内容或回收delegate仍会释放，不预建历史消息。
            active: !root.suppressed && (root.showContent || root.disclosureActive || (root.retainedCode && root.viewState.visibility === BlockViewRegistry.Visible))
            visible: root.showContent || root.disclosureActive
            asynchronous: true
            onStatusChanged: Design.PerformanceTrace.contentPhase(renderer, 2, status)
            source: Design.BlockRendererRegistry.sourceFor(root.rendererKind)
            onLoaded: {
                root.retainedCode = root.cacheableCode
                const content = item as Design.BlockRendererContent
                if (!content) return
                const textRenderer = item as Design.TextBlockRenderer
                if (textRenderer) {
                    textRenderer.runningNotice = Qt.binding(() => root.runningNotice)
                    textRenderer.preparation = Qt.binding(() => proseJob.item as Design.ProsePreparation)
                }
                content.block = Qt.binding(() => root.displayBlock)
                content.controller = Qt.binding(() => root.controller)
                content.messageId = Qt.binding(() => root.messageId)
                content.blockIndex = Qt.binding(() => root.blockIndex)
                content.outerWheel = Qt.binding(() => root.outerWheel)
                content.detached = Qt.binding(() => root.detached)
                content.pooled = Qt.binding(() => root.pooled)
                Design.PerformanceTrace.contentPhase(renderer, 2, 4)
            }
        }
    }
    }
    Loader {
        id: fallback
        active: renderer.status === Loader.Error && root.showContent
        width: root.width
        sourceComponent: Design.UnknownBlockRenderer {}
    }
    Connections {
        target: renderer.item
        ignoreUnknownSignals: true
        function onLinkActivated(link: string) { root.linkActivated(link) }
    }
}
