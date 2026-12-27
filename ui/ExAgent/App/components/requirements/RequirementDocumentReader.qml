pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 直接读取需求不可变版本；阅读历史不改任务归属，也不覆盖会话草稿。
Pane {
    id: root
    required property var controller
    required property var record
    readonly property string recordId: record.id || ""
    property int selectedRevision: 0
    property bool contentsOpen: false
    property bool notesOpen: false
    property bool canQuote: false
    property bool expanded: false
    property bool canResize: false
    signal resizeRequested()
    readonly property string selectedQuote: descriptionText.selectedText || acceptanceText.selectedText
    signal quoteRequested(string reference)
    readonly property var versions: record.versions || []
    readonly property var shown: versions.find(v => v.revision === selectedRevision) || versions[versions.length - 1] || ({})
    readonly property bool historical: !!shown.revision && shown.revision !== versions[versions.length - 1]?.revision
    signal closeRequested()
    // 以有效文档身份重置阅读位置；从两个“最新版”之间切换也必须重置。
    readonly property string documentKey: recordId + ":" + (shown.revision || 0)
    readonly property Flickable viewport: body.contentItem as Flickable
    onRecordIdChanged: { selectedRevision = 0; contentsOpen = false }
    onDocumentKeyChanged: {
        pendingHeading = null
        headingNavigation.stop()
        Qt.callLater(() => {
            descriptionText.clearSelection()
            acceptanceText.clearSelection()
            if (viewport) viewport.contentY = 0
        })
    }
    // 版本与原文一起进入草稿，历史引用不能被误认为最新审核结论。
    function quotedLines(value) {
        return value.replace(/\r\n?/g, "\n").split("\n").map(line => "> " + line).join("\n")
    }
    function referenceText() {
        return (shown.name || "") + " · v" + shown.revision + "\n"
                + quotedLines(selectedQuote)
    }
    function locate(item, offset = 0) {
        const flick = viewport
        if (!flick) return
        flick.contentY = Math.max(0, Math.min(item.mapToItem(documentBody, 0, offset).y,
            flick.contentHeight - flick.height))
        item.forceActiveFocus()
    }
    property var pendingHeading: null
    function openHeading(entry) {
        pendingHeading = { key: documentKey, section: entry.section, name: entry.name, attempts: 0 }
        headingNavigation.restart()
    }
    function followHeading(section, name) {
        const source = section === 0 ? descriptionText : acceptanceText
        // 需求正文与验收标准独立渲染；同名锚点只在点击来源内定位，不能串到另一份内容。
        if (name === "") openHeading({section: section, name: null})
        else if (source.headings.some(heading => heading.name === name))
            openHeading({section: section, name: name})
    }
    function cancelHeadingNavigation() { pendingHeading = null; headingNavigation.stop() }
    Connections {
        target: root.viewport
        function onMovementStarted() { root.cancelHeadingNavigation() }
    }
    onVisibleChanged: if (!visible) { pendingHeading = null; headingNavigation.stop() }
    Timer {
        id: headingNavigation
        interval: 16; repeat: true
        onTriggered: {
            const request = root.pendingHeading
            if (!request || request.key !== root.documentKey || !root.visible || ++request.attempts > 90) { stop(); root.pendingHeading = null; return }
            const target = request.section === 0 ? descriptionText : acceptanceText
            if (!descriptionText.layoutReady || !acceptanceText.layoutReady) return
            documentBody.ensurePolished()
            if (request.name === null) root.locate(request.section === 0 ? descriptionHeading : acceptanceHeading)
            else {
                const at = target.headingLocation(request.name)
                if (!at) return
                documentBody.ensurePolished()
                root.locate(at.item, at.y)
            }
            stop(); root.pendingHeading = null
        }
    }
    // 需求没有目录树。用同一行承载文档标题和操作，正文保留完整原文与版本。
    padding: width < 590 ? 14 : 24
    topPadding: 14
    bottomPadding: 14
    background: Rectangle { color: Design.Theme.background }
    contentItem: Item {
        ColumnLayout {
            anchors.fill: parent
            spacing: 12
            Design.DocumentReaderToolbar {
                Layout.fillWidth: true
                title: Design.UiText.get("需求文档")
                closable: true
                versions: root.versions
                versionLabel: Design.UiText.get("需求版本")
                versionIndex: root.versions.findIndex(v => v.revision === root.shown.revision)
                noteCount: (annotations.snapshot.notes || []).length
                historical: root.historical
                expanded: root.expanded
                canResize: root.canResize
                copyEnabled: !!root.shown.revision
                contentsOpen: root.contentsOpen
                notesOpen: root.notesOpen
                onCopyRequested: root.controller.copyText(root.shown.name + "\n\n" + root.shown.description + "\n\n" + Design.UiText.get("验收标准") + "\n\n" + root.shown.acceptance)
                onCloseRequested: root.closeRequested()
                onResizeRequested: root.resizeRequested()
                onVersionRequested: index => root.selectedRevision = root.versions[index].revision
                onLatestRequested: root.selectedRevision = 0
                onContentsRequested: root.contentsOpen = !root.contentsOpen
                onNotesRequested: {
                    root.notesOpen = !root.notesOpen
                    if (root.notesOpen) {
                        annotations.refresh()
                        annotations.capture(root.selectedQuote)
                        Qt.callLater(() => root.locate(annotations))
                    }
                }
            }
            Design.InterfaceLabel { visible: root.historical; Layout.fillWidth: true; text: Design.UiText.get("历史版本只读，返回最新版后新建任务。"); wrapMode: Text.Wrap; color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize }
            Design.RequirementDocumentContents {
                id: contents
                visible: root.contentsOpen; Layout.fillWidth: true
                entries: [{section: 0, name: null, title: Design.UiText.get("需求说明"), level: 0}]
                    .concat(descriptionText.headings.map(h => ({section: 0, name: h.name, title: h.title, level: h.level})))
                    .concat([{section: 1, name: null, title: Design.UiText.get("验收标准"), level: 0}])
                    .concat(acceptanceText.headings.map(h => ({section: 1, name: h.name, title: h.title, level: h.level})))
                onHeadingRequested: entry => root.openHeading(entry)
            }
            Design.DocumentReadingStrip {
                id: reading
                visible: !!root.shown.revision
                viewport: root.viewport
                identity: root.recordId && root.shown.revision ? "requirement:" + root.documentKey : ""
                results: [descriptionText, acceptanceText]
                sectionStarts: [descriptionHeading, acceptanceHeading]
                entries: contents.entries
                navigating: !!root.pendingHeading
                onHeadingRequested: entry => root.openHeading(entry)
            }
            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
            ScrollView {
                id: body
                WheelHandler {
                    target: null
                    // 只取消待处理定位，滚轮继续交给阅读视口，不拦截原生滚动。
                    blocking: false
                    onWheel: event => { root.cancelHeadingNavigation(); event.accepted = false }
                }
                Layout.fillWidth: true; Layout.fillHeight: true; contentWidth: availableWidth; clip: true
                ColumnLayout {
                    id: documentBody
                    width: Math.max(0, Math.min(body.availableWidth - (body.availableWidth >= 560 ? 48 : 0), 720)); x: (body.availableWidth-width)/2; spacing: 18
                    Design.InterfaceLabel {
                        Layout.fillWidth: true
                        // 一句话交付以需求原句作标题。正文已有完整原句时无需在上方再排印一次。
                        text: root.shown.name || ""
                        visible: !!text && !(root.shown.description || "").trim().startsWith(text.trim())
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Design.Theme.text
                        font.pixelSize: reading.proseSize + 3
                        font.weight: Font.DemiBold
                    }
                    Design.InterfaceLabel { id: descriptionHeading; text: Design.UiText.get("需求说明"); color: Design.Theme.text; font.pixelSize: reading.proseSize + 2; font.weight: Font.DemiBold; activeFocusOnTab: true }
                    Design.ProjectTaskResult {
                        id: descriptionText
                        proseSize: reading.proseSize
                        Layout.fillWidth: true; controller: root.controller; identity: "requirement:" + root.recordId + ":" + root.shown.revision; source: root.shown.description || ""
                        onTextSelected: text => acceptanceText.clearSelection()
                        onHeadingRequested: name => root.followHeading(0, name)
                    }
                    Design.InterfaceLabel { id: acceptanceHeading; text: Design.UiText.get("验收标准"); color: Design.Theme.text; font.pixelSize: reading.proseSize + 2; font.weight: Font.DemiBold; activeFocusOnTab: true }
                    Design.ProjectTaskResult {
                        id: acceptanceText
                        proseSize: reading.proseSize
                        Layout.fillWidth: true; controller: root.controller; identity: "acceptance:" + root.recordId + ":" + root.shown.revision; source: root.shown.acceptance || ""
                        onTextSelected: text => descriptionText.clearSelection()
                        onHeadingRequested: name => root.followHeading(1, name)
                    }
                    Design.RequirementDocumentAnnotations {
                        id: annotations
                        visible: root.notesOpen; Layout.fillWidth: true
                        controller: root.controller; requirementId: root.recordId
                        revision: root.shown.revision || 0; historical: root.historical
                        canQuote: root.canQuote
                        onNoteRequested: note => {
                            // 保留选区和批注的区别，交由会话原有入口追加草稿，不触发发送或审批。
                            const source = note.quote ? Design.UiText.get("原文") + "\n"
                                    + root.quotedLines(note.quote) + "\n\n" : ""
                            root.quoteRequested((root.shown.name || "") + " · v" + note.revision + "\n"
                                    + source + Design.UiText.get("批注") + "\n" + root.quotedLines(note.text))
                        }
                    }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                Design.InterfaceLabel { Layout.fillWidth: true; text: Design.UiText.get("选中文字后引用到会话，不会自动发送。"); color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize; wrapMode: Text.Wrap }
                Design.DialogAction {
                    text: Design.UiText.get("引用文字到会话")
                    enabled: root.canQuote && !!root.selectedQuote.trim()
                    onClicked: root.quoteRequested(root.referenceText())
                }
            }
        }
    }
}
