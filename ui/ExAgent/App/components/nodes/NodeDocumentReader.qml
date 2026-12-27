pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "NodeDocumentPresentation.js" as Presentation
import "EvidenceReceipt.js" as Evidence
// 每次只阅读一份执行成果；原文保持可查，批注固定到任务和内容摘要。
Item {
    id: dialog
    required property var controller
    property string releaseId: ""
    property string taskId: ""
    property var document: ({})
    property string failure: ""
    property bool inlineHeader: false
    property bool showFiles:true
    property bool preferReport: false
    property var fileHandler: null
    property bool showExecution: true
    property string memberId: ""
    property string threadSession: ""
    property var versions: []
    property bool canQuote: false
    property bool showQuoteAction: true
    property string readerTitle: Design.UiText.get("节点成果")
    property bool closable: false
    property bool canResize: false
    property bool expanded: false
    property var validateAction: null
    signal closeRequested()
    signal resizeRequested()
    readonly property int versionIndex: versions.findIndex(v => v.id === taskId)
    readonly property string versionName: versionIndex >= 0 ? "v" + versions[versionIndex].revision : ""
    property var noteDrafts: ({})
    property string editedKey: ""
    // 批注草稿按任务及原始内容指纹保存，版本号仅用于显示，不能用于判定归属。
    function hasPendingNotes() {
        // 当前版本以输入框为准，缓存中同键的旧草稿可能已经提交。
        return !!comment.text || !!quote.text || Object.keys(noteDrafts).some(key =>
            key !== editedKey && (!!noteDrafts[key].text || !!noteDrafts[key].quote))
    }
    function restoreNote() {
        if (!comment || !quote || editedKey === documentKey) return
        if (editedKey) noteDrafts[editedKey] = {text: comment.text, quote: quote.text, request: noteRequestId}
        editedKey = documentKey
        const saved = noteDrafts[editedKey] || {}
        comment.text = saved.text || ""
        quote.text = saved.quote || ""
        noteRequestId = saved.request || ""
    }
    function permitted() {
        return !!document.digest && document.id === taskId && (!validateAction || validateAction(taskId, document.digest))
    }
    property bool contentsOpen: false
    property string noteRequestId: ""
    property var pendingHeading: null
    readonly property string documentKey: taskId + ":" + (document.digest || "")
    readonly property Flickable viewport: body.contentItem as Flickable
    signal versionRequested(string task)
    signal quoteRequested(string reference, string task, string digest)
    function referenceText() {
        return [document.title || readerTitle, versionName, taskId, (document.digest || "").slice(0, 12)].filter(Boolean).join(" · ")
            + "\n" + prose.selectedText.replace(/\r\n?/g,"\n").split("\n").map(line=>"> "+line).join("\n")
    }
    function locate(item, offset = 0) {
        if(viewport)viewport.contentY=Math.max(0,Math.min(item.mapToItem(documentBody,0,offset).y,viewport.contentHeight-viewport.height))
    }
    function openHeading(name) {pendingHeading={key:documentKey,name:name,attempts:0};headingNavigation.restart()}
    function cancelNavigation(){pendingHeading=null;headingNavigation.stop()}
    onDocumentKeyChanged: {
        localFile = null
        cancelNavigation()
        restoreNote()
        Qt.callLater(() => { prose.clearSelection(); if(viewport)viewport.contentY=0 })
    }
    Component.onCompleted: restoreNote()
    onVisibleChanged: if(!visible)cancelNavigation()
    Timer {
        id:headingNavigation;interval:16;repeat:true
        onTriggered:{
            const request=dialog.pendingHeading
            if(!request || request.key!==dialog.documentKey || !dialog.visible || ++request.attempts>90){dialog.cancelNavigation();return}
            if(!prose.layoutReady)return
            documentBody.ensurePolished()
            const at=prose.headingLocation(request.name)
            if(!at)return
            documentBody.ensurePolished();dialog.locate(at.item,at.y);at.item.forceActiveFocus();dialog.cancelNavigation()
        }
    }
    Connections {target:dialog.viewport;function onMovementStarted(){dialog.cancelNavigation()}}
    onRawChanged:cancelNavigation()

    property bool raw: false
    property var fileTarget: null
    property var localFile: null
    // 旧入口仅使用运行时当前版本的清单。消息及验收仍交回各自的权限校验入口。
    function chooseOutput(item) {
        if (!item) {
            if (fileHandler) fileHandler(null)
            else localFile = null
            return
        }
        if (!permitted()) { chooseOutput(null); failure = Design.UiText.get("文件已变化或不可读取，请重新打开成果。"); return }
        if (fileHandler) { fileHandler(item); return }
        localFile = null
        const current = memberId ? controller.teamRuntime.employeeTaskDetails(memberId, taskId, "").document
                                 : controller.teamRuntime.projectVersionDocument(releaseId, taskId)
        const file = current?.digest === document.digest && current.outputs?.items?.find(f => f.file === item.file && f.sha256 === item.sha256)
        const url = String(file?.url || "")
        if (!url.startsWith("file:///") || !file.file || /[\\/]/.test(file.file)) {
            failure = Design.UiText.get("文件已变化或不可读取，请重新打开成果。")
            return
        }
        let directory
        try { directory = decodeURIComponent(url.slice(7, url.lastIndexOf("/"))) }
        catch (error) { failure = Design.UiText.get("文件已变化或不可读取，请重新打开成果。"); return }
        localFile = { directory, file:file.file,
                      threadArtifact:taskId, threadSession:threadSession }
    }
    property bool notesExpanded: false
    readonly property string displaySource: raw || Evidence.documentView(document.source || "") ? (document.source || "") : Presentation.format(document.source || "", text => Design.UiText.get(text))
    signal executionRequested(string task)
    signal refreshRequested()
    onTaskIdChanged: {raw=false;notesExpanded=false;failure=""}
    Connections {target: dialog.controller.teamRuntime; function onChanged(){ if(dialog.visible)dialog.refreshRequested() }}
    ColumnLayout {
        anchors.fill: parent
        Design.DeliveryFilePicker {
            Layout.fillWidth: true; Layout.fillHeight: true
            controller: dialog.controller
            files: dialog.showFiles && dialog.document.digest ? dialog.document.outputs?.items || [] : []
            target: dialog.fileHandler ? dialog.fileTarget : dialog.localFile
            scope: dialog.documentKey
            hasReport: true
            preferReport: dialog.preferReport
            title: dialog.readerTitle
            closable: dialog.closable
            onCloseRequested: dialog.closeRequested()
            onRequested: item => dialog.chooseOutput(item)
            report: ColumnLayout {
                anchors.fill:parent;spacing:8
        Design.DocumentReaderToolbar {
            Layout.fillWidth: true
            inlineHeader: dialog.inlineHeader
            title: dialog.document.title || dialog.readerTitle
            versions: dialog.versions
            versionLabel: Design.UiText.get("执行轮次")
            versionIndex: dialog.versionIndex
            noteCount: (dialog.document.annotations || []).length
            expanded: dialog.expanded
            canResize: dialog.canResize
            closable: false
            copyEnabled: !!dialog.document.digest
            hasOptions: true
            contentsEnabled: !dialog.raw
            contentsOpen: dialog.contentsOpen && !dialog.raw
            notesOpen: dialog.notesExpanded
            notesEnabled: !dialog.document.readOnly && !!dialog.document.digest
            onCopyRequested: { if (dialog.permitted()) dialog.controller.copyText(dialog.document.source || "") }
            onOptionsRequested: anchor => documentMenu.popup(anchor, 0, anchor.height)
            onCloseRequested: dialog.closeRequested()
            onResizeRequested: dialog.resizeRequested()
            onVersionRequested: index => dialog.versionRequested(dialog.versions[index].id)
            onContentsRequested: dialog.contentsOpen = !dialog.contentsOpen
            onNotesRequested: {
                dialog.notesExpanded = !dialog.notesExpanded
                if (dialog.notesExpanded) {
                    if (prose.selectedText && !dialog.raw) {
                        const generated = Presentation.generatedLabel(dialog.document.source, prose.selectedText, key => Design.UiText.get(key))
                        quote.text = !generated && prose.selectedText.length <= 1000 ? prose.selectedText : ""
                        dialog.failure = generated ? Design.UiText.get("排版标签不属于原文，可直接写批注或重新选择正文。")
                            : quote.text ? "" : Design.UiText.get("引用内容不能超过 1000 字，请缩小选区后重试。")
                    }
                    Qt.callLater(() => dialog.locate(notes))
                }
            }
        }
        Design.InterfaceLabel {visible:!!dialog.failure && !dialog.notesExpanded;Layout.fillWidth:true;text:Design.UiText.error(dialog.failure);color:Design.Theme.warning;wrapMode:Text.Wrap}
        Design.RequirementDocumentContents {visible:dialog.contentsOpen && !dialog.raw;Layout.fillWidth:true;entries: prose.headings.length ? prose.headings : [{title: dialog.document.title || dialog.readerTitle, level: 0, name: null}]
            onHeadingRequested: entry => { if (entry.name === null) dialog.locate(prose); else dialog.openHeading(entry.name) }}
        Design.DocumentReadingStrip {
            id: reading
            visible: !dialog.raw && !!dialog.document.digest && !!dialog.displaySource
            viewport: dialog.viewport
            identity: dialog.document.digest && dialog.taskId && dialog.document.id === dialog.taskId
                      ? JSON.stringify(["task", dialog.threadSession, dialog.memberId, dialog.releaseId, dialog.documentKey]) : ""
            results: [prose]
            entries: prose.headings
            navigating: !!dialog.pendingHeading
            onHeadingRequested: entry => dialog.openHeading(entry.name)
        }
        Rectangle {Layout.fillWidth:true;implicitHeight:1;color:Design.Theme.border}
        ScrollView {
            id:body;Layout.fillWidth:true;Layout.fillHeight:true;contentWidth:availableWidth;clip:true
            WheelHandler {
                target: null
                // 只取消目录定位，让正文视口继续处理同一次滚动。
                blocking: false
                onWheel: event => { dialog.cancelNavigation(); event.accepted = false }
            }
            ColumnLayout {
                id:documentBody;width:Math.max(0, Math.min(body.availableWidth - (body.availableWidth >= 560 ? 48 : 0), dialog.preferReport ? 720 : 780));x:(body.availableWidth-width)/2;spacing:16
            Design.InterfaceLabel {
                Layout.fillWidth: true
                // 工具栏已有节点名，正文自带一级标题时不再重复占用一行。
                visible: !dialog.inlineHeader && !prose.review && !!dialog.document.title && !!dialog.document.digest
                         && (dialog.raw || !/^\s*#[ \t]+\S/.test(dialog.displaySource))
                text: dialog.document.title || ""; textFormat: Text.PlainText
                font.pixelSize: Design.Theme.pageTitleSize; font.weight: Font.Medium; wrapMode: Text.Wrap
                color: Design.Theme.text
            }
            Design.InterfaceLabel {
                visible: dialog.inlineHeader && !dialog.raw && !!dialog.displaySource && !prose.layoutReady
                text: Design.UiText.get("正在加载…")
                color: Design.Theme.secondary
                font.pixelSize: Design.Theme.captionSize
            }
            Design.ProjectTaskResult {
                id: prose
                proseSize: reading.proseSize
                threadArtifact: dialog.memberId ? dialog.taskId : ""
                evidenceTask: dialog.taskId
                evidenceAllowed: () => dialog.permitted()
                threadSession: dialog.threadSession
                onHeadingRequested: name => dialog.openHeading(name)
                visible: !dialog.raw
                Layout.fillWidth: true
                controller: dialog.controller
                identity: dialog.taskId + ":" + dialog.document.digest + ":" + dialog.raw
                source: dialog.displaySource
            }
            TextArea {
                visible: dialog.raw; Layout.fillWidth: true; readOnly: true; selectByMouse: true
                text: dialog.document.source || ""; textFormat: TextEdit.PlainText; wrapMode: TextEdit.Wrap
                color: Design.Theme.text; font.family: Design.Theme.monoFont
                background: Rectangle {color: Design.Theme.surface;radius: Design.Theme.controlRadius}
            }
            Rectangle {Layout.fillWidth:true;implicitHeight:1;color:Design.Theme.border}
            Design.InterfaceLabel { visible: !!dialog.document.outputs?.missing?.length; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("部分引用文件不存在或不在授权目录，未作为交付产物收集。"); color: Design.Theme.warning }
            ColumnLayout {
                id:notes;visible:dialog.notesExpanded;Layout.fillWidth:true;spacing:12
                Design.InterfaceLabel {Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get("批注绑定此执行成果；不会自动发给 Agent 或放行审批。");color:Design.Theme.secondary;font.pixelSize:Design.Theme.captionSize}
            Rectangle { Layout.fillWidth: true;implicitHeight: 1;color: Design.Theme.border }
            Design.InterfaceLabel { text: Design.UiText.get("文档批注");color: Design.Theme.text;font.bold: true }
            Repeater {
                model: dialog.document.annotations || []
                delegate: ColumnLayout {
                    required property var modelData
                    Layout.fillWidth: true;spacing: 6
                    Design.InterfaceLabel { visible: !!parent.modelData.quote;Layout.fillWidth: true;textFormat: Text.PlainText;wrapMode: Text.Wrap;text: parent.modelData.quote;color: Design.Theme.secondary }
                    TextArea { Layout.fillWidth: true;readOnly: true;selectByMouse: true;wrapMode: TextEdit.Wrap;textFormat: TextEdit.PlainText;text: parent.modelData.text;color: Design.Theme.text;background: Rectangle {color: Design.Theme.selected;radius: Design.Theme.controlRadius} }
                    Design.InterfaceLabel { text: parent.modelData.createdAt;color: Design.Theme.muted;font.pixelSize: Design.Theme.captionSize }
                }
            }
            Design.DialogInput { id: quote;onTextChanged:dialog.noteRequestId="";Layout.fillWidth: true;maximumLength: 1000;placeholderText: Design.UiText.get("引用原文（可选，粘贴需要批注的片段）");Accessible.name: placeholderText }
            Design.DialogTextArea { id: comment;onTextChanged:dialog.noteRequestId="";Layout.fillWidth: true;Layout.preferredHeight: 100;placeholderText: Design.UiText.get("批注内容"); Accessible.name: Design.UiText.get("批注内容") }
            Design.DialogAction {
                text: Design.UiText.get("添加批注");enabled: !!dialog.document.digest && !!comment.text.trim() && comment.text.length<=2000 && dialog.controller.teamRuntime.writable && (!!dialog.releaseId || !!dialog.memberId) && !dialog.document.annotationError
                onClicked: {
                    // 同一请求重试保留标识；批注只写冻结成果，不触发执行或审批。
                    if (!dialog.permitted()) return
                    if(!dialog.noteRequestId)dialog.noteRequestId=dialog.controller.teamRuntime.newRequirementNoteRequestId()
                    const record={task:dialog.taskId,digest:dialog.document.digest,quote:quote.text,text:comment.text.trim()}
                    const ok=dialog.memberId
                        ? dialog.controller.teamRuntime.annotateEmployeeDocument(dialog.memberId,Object.assign({id:dialog.noteRequestId},record))
                        : dialog.controller.teamRuntime.annotateProjectDocument(Object.assign({release:dialog.releaseId},record))
                    if(ok) {
                        dialog.refreshRequested();quote.clear();comment.text="";dialog.failure="";dialog.noteRequestId=""
                    }else dialog.failure=dialog.controller.teamRuntime.versionError
                }
            }
            Design.InterfaceLabel { visible: !!dialog.failure || !!dialog.document.annotationError;Layout.fillWidth: true;wrapMode: Text.Wrap;text: Design.UiText.error(dialog.failure || dialog.document.annotationError);color: Design.Theme.warning }
            }
        }
    }
        RowLayout {
            Layout.fillWidth:true
            visible: dialog.showQuoteAction && !dialog.document.readOnly
            Design.InterfaceLabel {Layout.fillWidth:true;text:Design.UiText.get("选中文字后引用到会话，不会自动发送。");color:Design.Theme.secondary;font.pixelSize:Design.Theme.captionSize;wrapMode:Text.Wrap}
            Design.DialogAction {text:Design.UiText.get("引用文字到会话");enabled:dialog.canQuote && (!dialog.memberId || dialog.document.canQuote===true) && !dialog.raw && !!prose.selectedText.trim();onClicked: { if (dialog.permitted()) dialog.quoteRequested(dialog.referenceText(),dialog.taskId,dialog.document.digest) }}
        }
    }
        }

    }
    Design.ContextMenu {
        id:documentMenu
        Design.ContextMenuItem {text:Design.UiText.get(dialog.raw?"排版阅读":"查看原文");onTriggered: {
            if (!dialog.raw) reading.remember()
            dialog.raw = !dialog.raw
        }}
        Design.ContextMenuItem {visible: dialog.showExecution; enabled: dialog.showExecution; text:Design.UiText.get("查看执行");onTriggered:{dialog.executionRequested(dialog.taskId)}}
    }
}
