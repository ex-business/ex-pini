pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
import "NodeDocumentPresentation.js" as Presentation
import "EvidenceReceipt.js" as Evidence

// 复用工作区的后台 Markdown 准备与聊天正文/代码组件，不另造富文本引擎。
ColumnLayout {
    id: result
    required property var controller
    property string source: ""
    property string identity: ""
    property var review: Evidence.documentView(source)
    property bool inlineControls: true
    property bool jsonMode: false
    onJsonModeChanged: clearSelection()
    property string threadArtifact: ""
    property string threadSession: ""
    property bool codeWindowAllowed: true
    property int proseSize: 13
    property string selectedText: ""
    property int selectedBlock: -1
    // 同一文档宽度变化时模型会暂留旧结果，定位必须等待本轮输入完成。
    property bool awaitingPreparation: true
    readonly property bool layoutReady: !!review || !source || (!awaitingPreparation && (prepared.state === WorkspaceMarkdownModel.Ready || prepared.state === WorkspaceMarkdownModel.Failed))
    readonly property var headings: {
        if (review || !layoutReady) return []
        const entries = []
        for (const block of prepared.blocks)
            for (const anchor of (block.anchors || []))
                entries.push({ name: anchor.name, title: anchor.title || anchor.name, level: anchor.level || 1 })
        return entries
    }
    // 仅显式目录跳转时刷新排版，返回真实字形位置，不按文档长度估算滚动距离。
    function headingLocation(name) {
        if (review || !layoutReady || prepared.state !== WorkspaceMarkdownModel.Ready) return null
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
    // 仅保存段落序号和字符位置。正文重新换行后，按字形重新定位，不复用旧像素高度。
    function readingPoint(surface, top) {
        if (!sections.count) return null
        let lo = 0, hi = sections.count - 1
        while (lo < hi) {
            const mid = Math.ceil((lo + hi) / 2)
            const row = sections.itemAt(mid)
            if (!row) return null
            if (row.mapToItem(surface, 0, 0).y <= top + 1) lo = mid
            else hi = mid - 1
        }
        const row = sections.itemAt(lo) as Loader
        const item = row?.item
        if (!item) return null
        const y = item.mapToItem(surface, 0, 0).y
        const pos = typeof item.textPositionAt === "function" && top >= y
            ? item.textPositionAt(1, Math.min(top - y + 1, Math.max(0, item.height - 1))) : -1
        const baseline = pos < 0 ? 0 : item.textRectangle(pos).y
        return { block: lo, pos: pos, delta: top - y - baseline }
    }
    function readingY(surface, point) {
        const row = sections.itemAt(point.block) as Loader
        const item = row?.item
        if (!item) return null
        if (point.pos < 0) return item.mapToItem(surface, 0, 0).y + point.delta
        if (typeof item.textRectangle !== "function") return null
        item.prepareSourceLayout()
        return item.mapToItem(surface, 0, item.textRectangle(point.pos).y).y + point.delta
    }
    function currentHeading(point) {
        // 多个标题可能属于同一个 Markdown 块，按块内文字位置找最近的前置标题。
        for (let i = point.block; i >= 0; --i) {
            const row = sections.itemAt(i) as Loader
            const anchors = row?.blockData.anchors || []
            for (let n = anchors.length - 1; n >= 0; --n)
                if (i < point.block || anchors[n].position <= point.pos) return anchors[n].name
        }
        return null
    }
    signal readingRequested(bool opening)
    signal textSelected(string text)
    signal headingRequested(string name)
    onSourceChanged: { jsonMode=false; clearSelection() }
    onIdentityChanged: { jsonMode=false; clearSelection() }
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
        if (selectedParagraph) selectedParagraph.deselect()
        if (reviewLoader?.item) (reviewLoader.item as ReviewPanel)?.clearSelection()
        if (!sections) return
        for (let i = 0; i < sections.count; ++i) {
            const loader = sections.itemAt(i) as Loader
            const paragraph = loader?.item
            if (paragraph && typeof paragraph.clearSelection === "function") paragraph.clearSelection()
        }
    }
    WorkspaceMarkdownModel {
        id: prepared
        source: result.review ? "" : Presentation.format(result.source, text => Design.UiText.get(text))
        active: result.visible && !!result.source && !result.review
        filePath: "task-result:" + result.identity
        rootPath: ""
        dark: Design.Theme.dark
        previewWidth: Math.max(16, result.width)
        onInputChanged: result.awaitingPreparation = true
        onStateChanged: if (state === WorkspaceMarkdownModel.Ready || state === WorkspaceMarkdownModel.Failed) result.awaitingPreparation = false
        onBlocksChanged: result.clearSelection()
    }
    spacing: 14
    RowLayout {
        Layout.fillWidth: true
        visible: !!result.review && result.inlineControls
        spacing: 2
        Repeater {
            model: ["排版", "JSON"]
            delegate: AbstractButton {
                id: mode
                required property int index
                required property string modelData
                implicitHeight: 30; implicitWidth: 64
                hoverEnabled: true
                Accessible.name: modelData
                Accessible.role: Accessible.PageTab
                Accessible.onPressAction: mode.clicked()
                Accessible.selected: current
                readonly property bool current: result.jsonMode === (index === 1)
                onClicked: {
                    if (current) return
                    result.readingRequested(index === 1)
                    result.jsonMode = index === 1
                }
                contentItem: Caption {
                    text: mode.modelData; color: mode.current ? result.reviewTheme.accent : result.reviewTheme.secondary
                    horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                    font.weight: mode.current ? Font.DemiBold : Font.Normal
                }
                background: Rectangle {
                    radius: 6
                    color: mode.current ? Qt.alpha(result.reviewTheme.accent,0.10) : mode.hovered ? result.reviewTheme.hover : "transparent"
                    border.color: mode.visualFocus ? result.reviewTheme.accent : "transparent"
                }
            }
        }
        Item { Layout.fillWidth: true }
        Action { text: "复制原文"; onClicked: result.controller.copyText(result.source) }
    }
    Loader {
        Layout.fillWidth: true
        active: !!result.review && result.jsonMode
        visible: active
        sourceComponent: Paragraph {
            text: result.source; font.family: result.reviewTheme.monoFont
            font.pixelSize: Math.max(12, result.proseSize - 1)
        }
    }
    Loader {
        id: reviewLoader
        Layout.fillWidth: true
        visible: active && !result.jsonMode
        active: !!result.review
        sourceComponent: ReviewPanel {
            report: result.review || ({heading:"",decision:0,score:-1,summary:"",target:"",previous:"",revision:"",issues:[],counts:[],checked:[]})
            theme: Design.Theme
            onSelected: value => {result.selectedText=value; if (value) result.textSelected(value)}
        }
    }
    readonly property var reviewTheme: Design.Theme
    property var selectedParagraph: null
    function selectParagraph(value) {
        selectedText=value
        if (value) textSelected(value)
    }
    component Caption: Text {
        textFormat: Text.PlainText
        font.family: result.reviewTheme.font
        font.pixelSize: 12
        color: result.reviewTheme.secondary
    }
    component Paragraph: TextEdit {
        id: paragraph
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        readOnly: true
        selectByMouse: true
        textFormat: TextEdit.PlainText
        wrapMode: TextEdit.Wrap
        color: result.reviewTheme.text
        font.family: result.reviewTheme.font
        // 评审正文、证据与 JSON 都跟随当前文档字号，保留消息流的紧凑默认值。
        font.pixelSize: result.proseSize
        selectionColor: result.reviewTheme.accent
        selectedTextColor: result.reviewTheme.accentForeground
        onSelectedTextChanged: {
            if (selectedText) {
                const old = result.selectedParagraph
                result.selectedParagraph = paragraph
                if (old && old !== paragraph) old.deselect()
                result.selectParagraph(selectedText)
            } else if (result.selectedParagraph === paragraph) result.selectParagraph("")
        }
    }
    component Action: AbstractButton {
        id: action
        implicitWidth: contentItem.implicitWidth + 16
        implicitHeight: 30
        hoverEnabled: true
        contentItem: Caption {
            text: action.text; color: result.reviewTheme.accent
            verticalAlignment: Text.AlignVCenter; horizontalAlignment: Text.AlignHCenter
        }
        background: Rectangle {
            radius: 6; color: action.hovered || action.activeFocus ? result.reviewTheme.hover : "transparent"
        }
    }
    component ReviewPanel: ColumnLayout {
        id: panel
        required property var report
        required property var theme
        signal selected(string value)
        property bool showChecks: false
        property bool showMissing: false
        property bool showFields: false
        property int rowLimit: 24
        property var opened: ({"0":true})

        readonly property color statusColor: report.decision === 2 ? theme.danger : report.decision === 3 ? theme.warning : theme.accent
        function clearSelection() {
            if (result.selectedParagraph) result.selectedParagraph.deselect()
            result.selectedParagraph = null
            selected("")
        }
        function toggle(i) {
            result.readingRequested(!opened[i])
            clearSelection()
            const items = Object.assign({},opened)
            items[i] = !items[i]
            opened = items
        }
        onReportChanged: { clearSelection(); showChecks=!result.inlineControls && report.checked.length <= 5; showMissing=false; showFields=false; rowLimit=24; opened=({"0":true}) }
        spacing: 12
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Rectangle { implicitWidth: 4; implicitHeight: 18; radius: 2; color: panel.statusColor }
            Caption { text: panel.report.heading; color: panel.theme.text; font.pixelSize: result.proseSize + 2; font.weight: Font.DemiBold }
            Rectangle {
                visible: panel.report.decision > 0
                color: Qt.alpha(panel.statusColor,0.10); radius: 5
                implicitWidth: decision.implicitWidth+16; implicitHeight: 24
                Caption {
                    id: decision; anchors.centerIn: parent; font.weight: Font.DemiBold; color: panel.statusColor
                    text: ["","评审通过","需返工","待补充"][panel.report.decision]
                }
            }
            Item { Layout.fillWidth: true }
            Caption {
                visible: panel.report.score >= 0
                text: panel.report.score; font.pixelSize: 24; font.weight: Font.DemiBold; color: panel.theme.text
            }
            Caption { visible: panel.report.score >= 0; text: "/ 100" }
        }
        RowLayout {
            visible: !!panel.report.previous
            Layout.fillWidth: true
            Caption { text: "原评审  " + panel.report.previous }
            Item { Layout.fillWidth: true }
            Caption { text: "本轮  " + panel.report.revision; color: panel.theme.accent; font.weight: Font.Medium }
        }
        Paragraph {
            visible: !!panel.report.summary
            textFormat: TextEdit.RichText
            // 摘要在阅读状态下使用正文行距。原始 JSON 和复制入口仍保留原文。
            text: '<p style="margin:0;line-height:' + Math.round(result.proseSize * 1.8) + 'px">' + String(panel.report.summary || "")
                .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/\r?\n/g, "<br>") + '</p>'
        }
        Caption {
            visible: !!panel.report.closed?.length
            text: "已闭合  " + (panel.report.closed?.length || 0)
            font.pixelSize: result.proseSize + 1; font.weight: Font.DemiBold; color: panel.theme.text
        }
        Repeater {
            model: panel.report.closed || []
            delegate: RowLayout {
                id: fixed
                required property var modelData
                Layout.fillWidth: true; spacing: 12
                Caption {
                    Layout.alignment: Qt.AlignTop
                    text: fixed.modelData.code; color: panel.theme.accent; font.weight: Font.DemiBold
                }
                Paragraph { text: fixed.modelData.text }
            }
        }
        Repeater {
            model: panel.report.pending || []
            delegate: Rectangle {
                id: note
                required property string modelData
                Layout.fillWidth: true; implicitHeight: notice.implicitHeight+16
                radius: 6; color: Qt.alpha(panel.theme.warning,0.08)
                Paragraph {
                    id: notice
                    x: 8; y: 8; width: parent.width-16
                    text: note.modelData
                }
            }
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: panel.theme.divider }
        RowLayout {
            Layout.fillWidth: true
            visible: panel.report.issues.length > 0
            Caption {
                text: (panel.report.decision === 2 ? "整改清单" : panel.report.decision === 3 ? "补充要求" : "变更记录") + "  " + panel.report.issues.length
                font.pixelSize: result.proseSize + 1; font.weight: Font.DemiBold; color: panel.theme.text
            }
            Item { Layout.fillWidth: true }
            Repeater {
                model: panel.report.counts
                delegate: Caption {
                    required property int index
                    required property int modelData
                    visible: modelData > 0
                    text: "P"+index+" · "+modelData
                    font.weight: Font.Medium
                    color: index < 2 ? panel.theme.danger : panel.theme.warning
                }
            }
        }
        Repeater {
            model: panel.report.issues
            delegate: Rectangle {
                id: issue
                required property int index
                required property var modelData
                readonly property bool expanded: !!panel.opened[index] && modelData.details.length > 0
                readonly property color tint: modelData.priority < 0 ? panel.theme.accent : modelData.priority < 2 ? panel.theme.danger : panel.theme.warning
                Layout.fillWidth: true
                implicitHeight: itemLayout.implicitHeight+22
                color: panel.theme.surface
                border.color: issue.expanded ? Qt.alpha(panel.theme.accent,0.42) : panel.theme.border
                radius: 8
                ColumnLayout {
                    id: itemLayout
                    x: 12; y: 11; width: parent.width-24; spacing: 10
                    RowLayout {
                        Layout.fillWidth: true; spacing: 10
                        Caption {
                            Layout.alignment: Qt.AlignTop
                            Layout.topMargin: 2
                            text: issue.modelData.code || String(issue.index+1).padStart(2,"0")
                            font.weight: Font.DemiBold; color: issue.tint
                        }
                        Paragraph { text: issue.modelData.title; font.weight: Font.Medium }
                        Action {
                            Layout.alignment: Qt.AlignTop
                            visible: issue.modelData.details.length > 0
                            text: issue.expanded ? "收起" : "展开"
                            Accessible.name: text+" "+issue.modelData.code
                            onClicked: panel.toggle(issue.index)
                        }
                    }
                    Rectangle { visible: issue.expanded; Layout.fillWidth: true; implicitHeight: 1; color: panel.theme.divider }
                    Repeater {
                        model: issue.expanded ? issue.modelData.details : []
                        delegate: RowLayout {
                            id: detail
                            required property var modelData
                            Layout.fillWidth: true; spacing: 10
                            Caption {
                                Layout.alignment: Qt.AlignTop
                                Layout.topMargin: 1
                                Layout.preferredWidth: 36; text: detail.modelData.label
                                color: detail.modelData.label === "复验" ? panel.theme.accent : panel.theme.secondary
                                font.weight: Font.Medium
                            }
                            Paragraph { text: detail.modelData.text }
                        }
                    }
                }
            }
        }
        // 缺证与整改数量不一定相等。没有唯一编号时分别查看，避免把同一问题重复算作缺陷。
        Action {
            visible: !!panel.report.unmatched?.length
            text: (panel.showMissing ? "收起" : "查看") + "待补充项 · " + (panel.report.unmatched?.length || 0)
            onClicked: {result.readingRequested(!panel.showMissing); panel.clearSelection(); panel.showMissing = !panel.showMissing}
        }
        Repeater {
            model: panel.showMissing ? panel.report.unmatched || [] : []
            delegate: Paragraph {
                required property string modelData
                text: modelData
            }
        }
        Action {
            visible: panel.report.checked.length>0
            text: (panel.showChecks ? "收起" : "查看") + "已核对项 · " + panel.report.checked.length
            onClicked: {result.readingRequested(!panel.showChecks); panel.clearSelection(); panel.showChecks = !panel.showChecks}
        }
        // 在同一个只读文档里按序显示核对项，跨条拖选时不丢失前一段。
        // 只解释本地排版标记，评审内容按纯文本转义，避免外部资源加载。
        Paragraph {
            visible: panel.showChecks && panel.report.checked.length > 0
            textFormat: TextEdit.RichText
            text: visible ? panel.report.checked.map((item, i) => {
                const safe = String(item).replace(/&/g, "&amp;").replace(/</g, "&lt;")
                    .replace(/>/g, "&gt;").replace(/\r?\n/g, "<br>")
                const number = String(i + 1).padStart(2, "0")
                return '<p style="margin:0 0 12px 32px;text-indent:-32px;line-height:' + Math.round(result.proseSize * 22 / 14) + 'px">' +
                    '<span style="color:' + panel.theme.secondary + ';font-size:12px">' +
                    number + '&nbsp;&nbsp;&nbsp;</span>' + safe + '</p>'
            }).join("") : ""
        }
        Action {
            visible: !!panel.report.decision && !!panel.report.fields?.length
            text: panel.showFields ? "收起证据详情" : "查看证据详情"
            onClicked: {result.readingRequested(!panel.showFields); panel.clearSelection(); panel.showFields = !panel.showFields}
        }
        Repeater {
            model: panel.report.decision && !panel.showFields ? [] : (panel.report.fields || []).slice(0,panel.rowLimit)
            delegate: ColumnLayout {
                id: field
                required property var modelData
                Layout.fillWidth: true
                Layout.leftMargin: Math.min(modelData.level,5)*12
                spacing: 4
                Caption {
                    Layout.fillWidth: true
                    text: field.modelData.label
                    wrapMode: Text.Wrap
                    color: field.modelData.size ? panel.theme.accent : panel.theme.secondary
                    font.weight: Font.Medium
                }
                Paragraph { text: field.modelData.value }
            }
        }
        Action {
            visible: (!panel.report.decision || panel.showFields) && (panel.report.fields || []).length > panel.rowLimit
            text: "显示更多字段"
            onClicked: {result.readingRequested(true); panel.rowLimit+=24}
        }
        Caption {
            visible: !!panel.report.target
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: "关联任务  " + panel.report.target
        }
    }
    Label { visible: !result.source; text: Design.UiText.get("暂无任务结果"); color: Design.Theme.secondary }
    Label { visible: !!prepared.error; textFormat: Text.PlainText; text: Design.UiText.error(prepared.error); wrapMode: Text.Wrap; Layout.fillWidth: true; color: Design.Theme.warning }
    Design.StreamBlockRepeater {
        id: sections
        slotCount: result.review ? 0 : prepared.blocks.length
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
                    windowAllowed: result.codeWindowAllowed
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
                    proseSize: result.proseSize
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
