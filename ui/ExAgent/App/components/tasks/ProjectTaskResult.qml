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
    property bool originalJson: false
    onJsonModeChanged: { originalJson = false; clearSelection() }
    property string threadArtifact: ""
    property string evidenceTask: threadArtifact
    property string evidenceMessage: ""
    property var evidenceAllowed: null
    property string threadSession: ""
    property bool codeWindowAllowed: true
    property int proseSize: Design.Theme.bodySize
    property bool inMessage: false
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
        JsonSwitch { visible: result.jsonMode && result.width >= 320 }
        Action { text: "复制原文"; onClicked: result.controller.copyText(result.source) }
    }
    component JsonSwitch: Action {
        text: result.originalJson ? "缩进显示" : "原始格式"
        onClicked: {
            result.readingRequested(result.originalJson)
            result.clearSelection()
            result.originalJson = !result.originalJson
        }
    }
    RowLayout {
        Layout.fillWidth: true
        visible: (!result.inlineControls || result.width < 320) && !!result.review && result.jsonMode
        Item { Layout.fillWidth: true }
        JsonSwitch {}
    }
    Loader {
        id: jsonLoader
        transform: Design.EntranceMotion { id: jsonMotion; targetItem: jsonLoader; stationary: true; ready: jsonLoader.status === Loader.Ready }
        opacity: jsonMotion.contentOpacity
        Layout.fillWidth: true; Layout.minimumWidth: 0
        active: !!result.review && result.jsonMode
        visible: active
        sourceComponent: Rectangle {
            id: json
            readonly property int size: Math.max(13, result.proseSize - 2)
            readonly property var formatted: Presentation.jsonPreview(result.source, size)
            readonly property bool styled: !result.originalJson && !!formatted?.rich
            readonly property var ink: Presentation.receiptInk
            readonly property int gutter: styled && width >= 380 && lineNumbers.count ? 48 : 14
            radius: 11; color: ink.background
            // 依照实际段落起点绘制行号。窄栏和超过 256 行的长回执优先保留正文空间，避免大量委托。
            Repeater {
                id: lineNumbers
                model: {
                    if (!json.styled || json.width < 380) return []
                    if (!styledJson.text || !styledJson.length) return []
                    const text = styledJson.getText(0, styledJson.length)
                    const offsets = [0]
                    for (let i = 0; i < text.length; ++i) {
                        if (text[i] === "\n" || text[i] === "\u2029") offsets.push(i+1)
                        if (offsets.length > 256) return []
                    }
                    return offsets
                }
                delegate: Caption {
                    required property int index
                    required property int modelData
                    x: 6; width: 28
                    text: String(index + 1)
                    horizontalAlignment: Text.AlignRight
                    font.family: result.reviewTheme.monoFont
                    color: json.ink.line
                    y: {
                        if (!styledJson.width || !styledJson.implicitHeight) return 0
                        const rect = styledJson.positionToRectangle(modelData)
                        return styledJson.y + Math.round(rect.y + (rect.height - implicitHeight) / 2)
                    }
                }
            }
            implicitHeight: (styled ? styledJson.implicitHeight : plainJson.implicitHeight) + 24
            // 原文用固定纯文本控件，切换过程中也不让外部内容进入富文本解释器。
            Paragraph {
                id: styledJson
                visible: json.styled
                color: json.ink.text
                x: json.gutter; y: 12; width: Math.max(0, parent.width - json.gutter - 14)
                textFormat: TextEdit.RichText
                text: json.styled ? json.formatted.text : ""
                font.family: result.reviewTheme.monoFont; font.pixelSize: json.size
            }
            Paragraph {
                id: plainJson
                visible: !json.styled
                color: json.ink.text
                x: json.gutter; y: 12; width: Math.max(0, parent.width - json.gutter - 14)
                text: json.styled ? "" : result.originalJson || !json.formatted ? result.source : json.formatted.text
                font.family: result.reviewTheme.monoFont; font.pixelSize: json.size
            }
        }
    }
    Loader {
        id: reviewLoader
        transform: Design.EntranceMotion { id: reviewMotion; targetItem: reviewLoader; stationary: true; ready: reviewLoader.status === Loader.Ready }
        opacity: reviewMotion.contentOpacity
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
        font.pixelSize: Design.Theme.captionSize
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
        // 消息和文档共用正文基准，放大阅读时证据与 JSON 同步调整。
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
    // 每组步骤在同一个只读文本中，支持连续拖选。只有本地生成的排版标签可以进入富文本。
    component BrowserPlan: ColumnLayout {
        id: planView
        required property var plan
        property bool shotsOnly: false
        property bool locators: false
        spacing: 10
        function beginChange(opening) {
            result.readingRequested(opening)
            result.clearSelection()
        }
        function safeText(value) {
            return String(value).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;")
                .replace(/\r?\n/g,"<br>")
        }
        // 只在有可信任务或消息归属的阅读器中索引图片，模型正文不能提供预览路径。
        readonly property var runtime: result.controller?.teamRuntime || null
        property var images: ({})
        function request(group, step) {
            if (!visible || !runtime || (!result.evidenceTask && !result.evidenceMessage) ||
                (result.evidenceAllowed && !result.evidenceAllowed())) return {}
            return runtime.browserPlanImages(result.evidenceTask, result.evidenceMessage, result.source, group, step)
        }
        function refreshImages() {
            if (!visible || !plan || !plan.shots) return
            images = request(0, 0)
        }
        function resetImages() {
            images = ({})
            if (preview) preview.close()
            if (visible) Qt.callLater(refreshImages)
        }
        Component.onCompleted: Qt.callLater(refreshImages)
        onVisibleChanged: resetImages()
        Connections {
            target: result
            function onIdentityChanged() { planView.resetImages() }
            function onEvidenceTaskChanged() { planView.resetImages() }
            function onEvidenceMessageChanged() { planView.resetImages() }
        }
        // 控制器的 NOTIFY 共用 workspaceChanged 和 sessionChanged，以实际标识变化为准。
        readonly property string owner: JSON.stringify([result.controller?.currentProjectId,
            result.controller?.currentSessionId, result.controller?.previewMode])
        onOwnerChanged: resetImages()
        onRuntimeChanged: resetImages()
        Connections {
            target: planView.runtime
            function onChanged() {
                if (preview.visible) Qt.callLater(planView.verifyOpenImage)
                // 只为尚在等取证的已打开节点补取索引，不轮询每条消息的会话索引。
                if (planView.visible && result.evidenceTask && !Object.keys(planView.images).length && !refresh.running)
                    refresh.start()
            }
        }
        Timer { id: refresh; interval: 1500; onTriggered: planView.refreshImages() }
        // 其他任务更新不应打断阅读。只为当前打开的一张图持续复核其授权和绑定。
        function verifyOpenImage() {
            if (!preview.visible || !preview.photo.url) return
            if (!request(0,0)[preview.stepKey]) {
                preview.close()
                images = ({})
            }
        }
        Timer {
            interval: 2000; repeat: true; running: preview.visible && !!preview.photo.url
            onTriggered: planView.verifyOpenImage()
        }
        function openImage(group, step) {
            if (!images[group + "/" + step]) return
            const photo = request(group,step)
            preview.caption = "第 " + group + " 组   /   第 " + step + " 步     " +
                plan.groups[group - 1].steps[step - 1].raw
            preview.stepKey = group + "/" + step
            preview.original = false
            preview.photo = photo
            preview.open()
            if (!photo.url) refreshImages()
        }
        Popup {
            id: preview
            // 仅预览层轻微缩放，原图尺寸、平移和验权不参与动画。
            enter: Design.PreviewTransition {}
            exit: Design.PreviewTransition { closing: true }
            parent: Overlay.overlay
            anchors.centerIn: parent
            width: Math.min(1320, (parent?.width || 1000) - 48)
            height: Math.min(900, (parent?.height || 700) - 48)
            padding: 14; modal: true; focus: true
            property var photo: ({})
            property string caption
            property string stepKey
            property bool original: false
            onClosed: { photo = ({}); caption = "" }
            background: Rectangle { color: result.reviewTheme.background; radius: 12 }
            contentItem: ColumnLayout {
                spacing: 12
                RowLayout {
                    Layout.fillWidth: true
                    Caption {
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        text: preview.caption; elide: Text.ElideRight
                        font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium; color: result.reviewTheme.text
                    }
                    Caption {
                        visible: !!preview.photo.url && preview.width >= 540
                        text: visible ? preview.photo.width + " × " + preview.photo.height : ""
                    }
                    Action {
                        visible: !!preview.photo.url
                        text: preview.original ? "适应窗口" : "原始尺寸"
                        onClicked: preview.original = !preview.original
                    }
                    Design.IconButton { iconName: "close"; tooltip: "关闭预览"; onClicked: preview.close() }
                }
                Flickable {
                    id: canvas
                    Layout.fillWidth: true; Layout.fillHeight: true; Layout.minimumHeight: 0
                    clip: true; boundsBehavior: Flickable.StopAtBounds
                    contentWidth: Math.max(width, picture.width)
                    contentHeight: Math.max(height, picture.height)
                    Image {
                        id: picture
                        anchors.centerIn: parent
                        width: preview.original ? implicitWidth : canvas.width
                        height: preview.original ? implicitHeight : canvas.height
                        fillMode: Image.PreserveAspectFit
                        cache: false
                        source: preview.visible ? preview.photo.url || "" : ""
                    }
                    Caption {
                        visible: !preview.photo.url || picture.status === Image.Error
                        anchors.centerIn: parent
                        text: "实拍已变化或不可读取，请重新打开报告。"
                    }
                    ScrollBar.horizontal: ScrollBar {}
                    ScrollBar.vertical: ScrollBar {}
                }
            }
        }
        function lines(steps, available, group) {
            const size = result.proseSize
            const tight = available < size * 22
            const indent = tight ? 3 * size : 8 * size
            const ink = result.reviewTheme
            // 依据原始索引编号，筛选截图点或切换定位信息不改变步骤身份。
            return steps.map(step => {
                const shot = step.op === "snap"
                const emphasis = shot || step.op === "size"
                const number = String(step.number).padStart(2,"0")
                const gap = tight ? "　" : "　　"
                const linked = shot && !!planView.images[group + "/" + step.number]
                const color = linked ? ink.accent : shot ? ink.secondary : emphasis ? ink.text : ink.secondary
                const label = shot ? (linked ? "查看实拍" : "计划截图") : step.action
                const action = label + "　".repeat(tight ? 1 : 5 - label.length)
                const detail = planView.locators ? step.raw : step.title
                const content = '<span style="color:' + color + ';font-weight:' + (emphasis ? 600 : 400) + '">' +
                    action + '</span><span style="color:' + ink.text + '">' + planView.safeText(detail) + '</span>'
                return '<p style="white-space:pre-wrap;margin:0 0 9px ' + indent + 'px;text-indent:-' + indent +
                    'px;line-height:' + Math.round(size * 1.62) + 'px">' +
                    '<span style="color:' + ink.secondary + ';font-size:' + Design.Theme.captionSize + 'px">' + number + gap + '</span>' +
                    (linked ? '<a style="text-decoration:none" href="shot-' + step.number + '">' + content + '</a>' : content) + '</p>'
            }).join("")
        }
        onPlanChanged: { shotsOnly = false; locators = false; resetImages() }
        Flow {
            Layout.fillWidth: true; Layout.minimumWidth: 0
            spacing: 6
            Caption {
                height: 30; verticalAlignment: Text.AlignVCenter
                text: (planView.plan.grouped ? planView.plan.groups.length + " 组   ·   " : "") +
                    planView.plan.total + " 步   ·   " + planView.plan.shots + " 个截图点"
            }
            Action {
                visible: planView.plan.shots > 0
                text: planView.shotsOnly ? "全部步骤" : "只看截图点"
                onClicked: {
                    planView.beginChange(planView.shotsOnly)
                    planView.shotsOnly = !planView.shotsOnly
                }
            }
            Action {
                visible: !planView.shotsOnly
                text: planView.locators ? "简洁显示" : "显示定位信息"
                onClicked: {
                    planView.beginChange(!planView.locators)
                    planView.locators = !planView.locators
                }
            }
        }
        Repeater {
            model: planView.plan.groups
            delegate: ColumnLayout {
                id: scene
                required property int index
                required property var modelData
                property bool showSteps: index === 0
                property bool showShots: true
                readonly property bool expanded: planView.shotsOnly ? showShots : showSteps
                Layout.fillWidth: true; Layout.minimumWidth: 0
                spacing: 10
                Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: result.reviewTheme.divider }
                AbstractButton {
                    id: heading
                    visible: planView.plan.grouped
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    hoverEnabled: true
                    verticalPadding: 4; horizontalPadding: 2
                    Accessible.name: "第 " + (scene.index + 1) + " 组 " + scene.modelData.codes +
                        (scene.expanded ? " 收起步骤" : " 展开步骤")
                    contentItem: RowLayout {
                        spacing: 10
                        Design.Icon {
                            name: scene.expanded ? "down" : "right"
                            color: result.reviewTheme.secondary
                            implicitHeight: 14; implicitWidth: 14
                        }
                        Caption {
                            text: "第 " + (scene.index + 1) + " 组"
                            font.pixelSize: result.proseSize + 1; font.weight: Font.DemiBold
                            color: result.reviewTheme.text
                        }
                        Caption {
                            Layout.fillWidth: true; Layout.minimumWidth: 0
                            text: scene.modelData.codes; wrapMode: Text.Wrap
                            color: result.reviewTheme.accent
                        }
                        Caption {
                            visible: heading.width >= 300
                            text: scene.modelData.steps.length + " 步  ·  " + scene.modelData.shots + " 个截图点"
                        }
                    }
                    background: Rectangle {
                        radius: 6; color: heading.hovered || heading.visualFocus ? result.reviewTheme.hover : "transparent"
                    }
                    onClicked: {
                        planView.beginChange(!scene.expanded)
                        if (planView.shotsOnly) scene.showShots = !scene.showShots
                        else scene.showSteps = !scene.showSteps
                    }
                }
                Design.RevealSection {
                    id: stepSection
                    expanded: scene.expanded
                    Rectangle {
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        visible: !!scene.modelData.expected
                        implicitHeight: expected.implicitHeight + 20
                        color: result.reviewTheme.sidebar; radius: 8
                        Paragraph {
                            id: expected
                            x: 12; y: 10; width: Math.max(0,parent.width - 24)
                            textFormat: TextEdit.RichText
                            text: '<p style="white-space:pre-wrap;margin:0;line-height:' + Math.round(result.proseSize * 1.65) +
                                'px"><b>预期结果　</b>' + planView.safeText(scene.modelData.expected) + '</p>'
                        }
                    }
                    Paragraph {
                        id: stepText
                        Layout.leftMargin: 4
                        textFormat: TextEdit.RichText
                        text: !stepSection.displayed ? "" : planView.shotsOnly && !scene.modelData.shots ? "本组未安排截图" :
                            planView.lines(planView.shotsOnly ? scene.modelData.steps.filter(s => s.op === "snap") :
                                          scene.modelData.steps, scene.width, scene.index + 1)
                        onLinkActivated: link => {
                            const match = /^shot-([0-9]+)$/.exec(link)
                            if (match) planView.openImage(scene.index + 1, Number(match[1]))
                        }
                        HoverHandler {
                            enabled: !!stepText.hoveredLink
                            cursorShape: Qt.PointingHandCursor
                        }
                    }
                }
            }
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
            Caption { text: panel.report.heading; color: panel.theme.text; font.pixelSize: result.proseSize + 3; font.weight: Font.DemiBold }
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
                text: panel.report.score; font.pixelSize: Design.Theme.displaySize; font.weight: Font.DemiBold; color: panel.theme.text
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
            visible: !!panel.report.summary && !panel.report.plan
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
        Loader {
            Layout.fillWidth: true; Layout.minimumWidth: 0
            active: !!panel.report.plan
            visible: active
            sourceComponent: BrowserPlan { plan: panel.report.plan }
        }
        Rectangle { visible: !panel.report.plan; Layout.fillWidth: true; implicitHeight: 1; color: panel.theme.divider }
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
                    Design.RevealSection {
                        id: issueBody
                        expanded: issue.expanded
                        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: panel.theme.divider }
                        Repeater {
                            model: issueBody.displayed ? issue.modelData.details : []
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
        }
        // 缺证与整改数量不一定相等。没有唯一编号时分别查看，避免把同一问题重复算作缺陷。
        Action {
            visible: !!panel.report.unmatched?.length
            text: (panel.showMissing ? "收起" : "查看") + "待补充项 · " + (panel.report.unmatched?.length || 0)
            onClicked: {result.readingRequested(!panel.showMissing); panel.clearSelection(); panel.showMissing = !panel.showMissing}
        }
        Design.RevealSection {
            id: missingBody
            expanded: panel.showMissing
            Repeater {
                model: missingBody.displayed ? panel.report.unmatched || [] : []
                delegate: Paragraph {
                    required property string modelData
                    text: modelData
                }
            }
        }
        Action {
            visible: panel.report.checked.length>0
            text: (panel.showChecks ? "收起" : "查看") + "已核对项 · " + panel.report.checked.length
            onClicked: {result.readingRequested(!panel.showChecks); panel.clearSelection(); panel.showChecks = !panel.showChecks}
        }
        // 在同一个只读文档里按序显示核对项，跨条拖选时不丢失前一段。
        // 只解释本地排版标记，评审内容按纯文本转义，避免外部资源加载。
        Design.RevealSection {
            id: checksBody
            expanded: panel.showChecks && panel.report.checked.length > 0
            Paragraph {
                textFormat: TextEdit.RichText
                text: checksBody.displayed ? panel.report.checked.map((item, i) => {
                    const safe = String(item).replace(/&/g, "&amp;").replace(/</g, "&lt;")
                        .replace(/>/g, "&gt;").replace(/\r?\n/g, "<br>")
                    const number = String(i + 1).padStart(2, "0")
                    return '<p style="margin:0 0 12px 32px;text-indent:-32px;line-height:' + Math.round(result.proseSize * 22 / 14) + 'px">' +
                        '<span style="color:' + panel.theme.secondary + ';font-size:' + Design.Theme.captionSize + 'px">' +
                        number + '&nbsp;&nbsp;&nbsp;</span>' + safe + '</p>'
                }).join("") : ""
            }
        }
        Action {
            visible: !!panel.report.decision && !!panel.report.fields?.length
            text: panel.showFields ? "收起证据详情" : "查看证据详情"
            onClicked: {result.readingRequested(!panel.showFields); panel.clearSelection(); panel.showFields = !panel.showFields}
        }
        // 消息、节点和评审附加信息共享键值排版。大对象按原顺序增量展开，避免创建无界委托。
        Design.RevealSection {
            id: fieldSection
            expanded: !!panel.report.fields?.length && (!panel.report.decision || panel.showFields)
            ColumnLayout {
                id: fields
                Layout.fillWidth: true; Layout.minimumWidth: 0
                spacing: 8
                Repeater {
                    model: fieldSection.displayed ? panel.report.fields.slice(0,panel.rowLimit) : []
                    delegate: GridLayout {
                        id: field
                        required property var modelData
                        required property int index
                        readonly property bool group: modelData.size > 0
                        readonly property bool numbered: !!modelData.ordinal
                        readonly property real keyWidth: numbered ? 30 : Math.min(148, Math.floor(fields.width * 0.30))
                        readonly property bool stacked: !numbered && (fields.width < 340 ||
                            key.implicitWidth > keyWidth || (!group && (modelData.value.length > 100 || modelData.value.includes("\n"))))
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        Layout.leftMargin: Math.min(modelData.level,5) * (fields.width < 400 ? 8 : 14)
                        Layout.topMargin: group && index ? 8 : 0
                        columns: stacked ? 1 : 2
                        columnSpacing: 10; rowSpacing: 4
                        Paragraph {
                            id: key
                            Layout.alignment: Qt.AlignTop
                            Layout.fillWidth: field.stacked
                            Layout.preferredWidth: field.stacked ? -1 : field.keyWidth
                            Layout.maximumWidth: field.stacked ? Infinity : field.keyWidth
                            text: field.numbered ? String(field.modelData.ordinal).padStart(2,"0") : field.modelData.label
                            font.pixelSize: field.group ? result.proseSize : Math.max(Design.Theme.captionSize, result.proseSize - 1)
                            font.weight: field.group ? Font.DemiBold : Font.Medium
                            color: field.group ? panel.theme.text : panel.theme.secondary
                        }
                        Paragraph {
                            text: field.modelData.value
                            font.pixelSize: field.group ? Design.Theme.captionSize : result.proseSize
                            color: field.group ? panel.theme.secondary : panel.theme.text
                        }
                    }
                }
                Action {
                    visible: (panel.report.fields || []).length > panel.rowLimit
                    text: "显示更多字段  ·  余 " + Math.max(0,(panel.report.fields || []).length - panel.rowLimit) + " 项"
                    onClicked: { result.readingRequested(true); panel.rowLimit += 24 }
                }
            }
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
                    // 只在任务展示中应用阅读字号，不改工作区文件预览或模型里的原文。
                    displayHtml: Presentation.readingHtml(slot.blockData.html || "", result.proseSize, result.inMessage, Design.Theme.secondary)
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
