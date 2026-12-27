pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

ColumnLayout {
    id: root
    required property EditorDocument document
    signal previewRequested()
    signal documentAttached(var textDocument)
    signal sourceViewportChanged(int line, real fraction)
    property bool syncingViewport: false
    property bool sourceLayoutDirty: true
    onWidthChanged: sourceLayoutDirty=true
    function prepareSourceLayout() { if(sourceLayoutDirty){editor.ensurePolished();sourceLayoutDirty=false} }
    function sourceLocation() {
        if (!document || document.largeFile) return ({line:1,fraction:0})
        const view=scroll.contentItem
        const position=editor.positionAt(editor.padding,view.contentY+editor.padding)
        const rect=editor.positionToRectangle(position)
        return ({line:document.lineAt(position)+1,fraction:Math.max(0,Math.min(1,(view.contentY+editor.padding-rect.y)/Math.max(1,rect.height)))})
    }
    function scrollToSourceLine(line, fraction) {
        if (!document || !ready) return
        if (document.largeFile) { if(largeLoader.item)document.page.goToLine(line);return }
        syncingViewport=true
        prepareSourceLayout()
        const rect=editor.positionToRectangle(document.lineOffset(Math.max(0,line-1)))
        const view=scroll.contentItem
        view.contentY=Math.max(0,Math.min(Math.max(0,view.contentHeight-view.height),rect.y-editor.padding+fraction*rect.height))
        Qt.callLater(()=>{root.syncingViewport=false})
    }
    property bool ready: false
    property bool locatingCursor: false
    property var boundDocument: null
    property bool showPreviewAction: true
    property bool showLanguageTools: true
    readonly property bool compactToolbar: width < 600
    spacing: 0
    readonly property int selectionLength: largeLoader.item ? largeLoader.item.selectionLength : Math.abs(editor.selectionEnd-editor.selectionStart)
    function clearSelection() { if(largeLoader.item)largeLoader.item.clearSelection();else editor.deselect() }
    function selectedContent() { return largeLoader.item ? largeLoader.item.selectedContent() : editor.selectedText }
    function attachDocument() { if (root.ready && root.document && editor && editor.textDocument) { const changed=boundDocument!==root.document; if(!root.document.largeFile){ root.document.attach(editor.textDocument,Design.Theme.dark); displayBinding.refresh(); } boundDocument=root.document; documentAttached(editor.textDocument); if(changed)locateTimer.restart() } }
    function locateCursor() {
        if (!document || !ready) return
        if(document.largeFile){if(largeLoader.item)largeLoader.item.locate();return}
        locatingCursor=true
        editor.select(document.cursorStart,document.cursorEnd)
        const rect=editor.positionToRectangle(document.cursorStart)
        const view=scroll.contentItem
        view.contentY=Math.max(0,Math.min(view.contentHeight-view.height,rect.y-view.height/3))
        view.contentX=Math.max(0,Math.min(view.contentWidth-view.width,rect.x-view.width/4))
        locatingCursor=false
    }
    Connections { target: root.document; function onContentChanged() { root.sourceLayoutDirty=true } function onCursorRequested() { root.locateCursor(); root.focusEditor() } }
    function focusEditor() { if(largeLoader.item)largeLoader.item.focusEditor();else editor.forceActiveFocus() }
    Component.onCompleted: { ready=true; attachDocument() }
    Component.onDestruction: { ready=false; displayBinding.active=false }
    // 文档切换销毁旧视图时自动取消定位，避免延迟回调访问失效的大文件视图。
    Timer { id:locateTimer;interval:0;onTriggered:root.locateCursor() }
    onDocumentChanged: { sourceLayoutDirty=true; attachDocument() }
    Connections {
        target: scroll.contentItem
        function onContentYChanged() { if(root.ready && root.visible && !root.syncingViewport && !displayBinding.restoring && root.document && !root.document.largeFile){const at=root.sourceLocation();root.sourceViewportChanged(at.line,at.fraction)} }
    }
    Connections { target: EditorDisplayPreferences; function onChanged(){root.sourceLayoutDirty=true} }
    Connections { target: Design.Theme; function onDarkChanged() { root.attachDocument() } }
    Shortcut { sequences: [StandardKey.Save]; enabled: (editor.activeFocus || (largeLoader.item && largeLoader.item.editingFocus)) && !!root.document; onActivated: root.document.save() }
    Shortcut { sequence:"Shift+Tab";enabled:editor.activeFocus && !!languageTools.service && languageTools.service.snippetActive;onActivated:languageTools.service.moveSnippet(-1) }
    Timer { id:snippetCursorTimer;interval:0;onTriggered:if(languageTools.service && !root.locatingCursor)languageTools.service.snippetCursor(editor.selectionStart,editor.selectionEnd) }
    Shortcut { sequence: Qt.platform.os === "osx" ? "Ctrl+Return" : "Ctrl+Space"; enabled: editor.activeFocus && !!languageTools.service; onActivated: languageTools.completion() }
    Shortcut { sequence: "F12"; enabled: editor.activeFocus && !!languageTools.service; onActivated: languageTools.definition() }
    Shortcut { sequence: "F2"; enabled: editor.activeFocus && !!languageTools.service; onActivated: languageTools.rename() }
    property var actionAnchor
    function showCodeActions(anchor) { actionAnchor = anchor; editorActions.popup(anchor, 0, anchor.height) }
    Design.ContextMenu {
        id: editorActions
        Design.ContextMenuItem { iconName: "code"; enabled: false; visible: root.showLanguageTools; text: Design.UiText.get(languageTools.service && languageTools.service.state === 2 ? "语言服务已连接" : "语言服务未连接，请先配置连接") }
        Design.ContextMenuItem { iconName: "save"; text: Design.UiText.get("保存"); shortcutLabel: Qt.platform.os === "osx" ? "⌘S" : "Ctrl+S"; enabled: !!root.document && root.document.editable; onTriggered: { root.document.save(); root.focusEditor() } }
        Design.ContextMenuItem { text: Design.UiText.get("撤销"); enabled: !!root.document && root.document.undoAvailable; onTriggered: root.document.largeFile ? root.document.undo() : editor.undo() }
        Design.ContextMenuItem { text: Design.UiText.get("重做"); enabled: !!root.document && root.document.redoAvailable; onTriggered: root.document.largeFile ? root.document.redo() : editor.redo() }
        Design.ContextMenuItem { text: Design.UiText.get("补全"); visible: root.showLanguageTools; enabled: !!languageTools.service && languageTools.service.state === 2; onTriggered: languageTools.completion() }
        Design.ContextMenuItem { text: Design.UiText.get("转到定义"); visible: root.showLanguageTools; enabled: !!languageTools.service && languageTools.service.state === 2; onTriggered: languageTools.definition() }
        Design.ContextMenuItem { iconName: "edit"; text: Design.UiText.get("重命名"); visible: root.showLanguageTools; enabled: !!languageTools.service && languageTools.service.state === 2; onTriggered: languageTools.rename() }
        Design.ContextMenuItem { text: Design.UiText.get("诊断"); visible: root.showLanguageTools; enabled: !!languageTools.service && languageTools.service.diagnostics.length > 0; onTriggered: languageTools.showDiagnostics() }
        Design.ContextMenuItem { iconName: "code"; text: Design.UiText.get("语言服务设置"); visible: root.showLanguageTools; enabled: !!languageTools.service; onTriggered: languageTools.settings() }
    }
    Label { visible: !!root.document && !!root.document.error; text: root.document ? Design.UiText.get(root.document.error) : ""; textFormat: Text.PlainText; color: Design.Theme.warning; wrapMode: Text.Wrap; Layout.fillWidth: true; Layout.leftMargin: 12; Layout.rightMargin: 12 }
    RowLayout {
        visible: root.document && root.document.state===EditorDocument.Conflict; Layout.margins: 8
        DialogAction { text: Design.UiText.get("重新载入…"); onClicked: { decision.targetDocument=root.document; decision.overwrite=false; decision.open() } }
        DialogAction { text: Design.UiText.get("覆盖保存…"); onClicked: { decision.targetDocument=root.document; decision.overwrite=true; decision.open() } }
    }
    EditorLanguageTools {
        id: languageTools
        visible: false
        compact: true
        Layout.fillWidth: true; Layout.leftMargin: 8; Layout.rightMargin: 8
        editor: editor; service: root.document && !root.document.largeFile ? root.document.languageService : null
    }
    Label {
        visible: !!root.document && root.document.largeFile
        text: Design.UiText.get("大文件模式：保留编辑、撤销与保存；关闭语法分析和 LSP，容量上限 8 MiB。")
        font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary; wrapMode: Text.Wrap; Layout.fillWidth: true; Layout.leftMargin: 12; Layout.rightMargin: 12
    }
    Design.EditorDisplayBinding { id: displayBinding; textEditor: editor; viewport: scroll }
    ScrollView {
        id: scroll
        // 文档装载可能同步触发文本宽度变化。布局后再回填，断开视口与编辑器宽度互相触发的环。
        readonly property real targetWidth: editor.wrapMode === TextEdit.NoWrap
            ? Math.max(availableWidth, Math.ceil(editor.contentWidth) + editor.leftPadding + editor.rightPadding)
            : availableWidth
        function publishWidth() { contentWidth = Math.max(0, targetWidth) }
        onTargetWidthChanged: Qt.callLater(publishWidth)
        Component.onCompleted: Qt.callLater(publishWidth)
        visible: !root.document || !root.document.largeFile
        Layout.fillWidth: true; Layout.fillHeight: true
        clip: true
        TextArea {
            id: editor
            width: scroll.contentWidth
            height: Math.max(scroll.availableHeight,contentHeight+topPadding+bottomPadding)
            objectName: "workspaceTextEditor"
            textFormat: TextEdit.PlainText
            wrapMode: EditorDisplayPreferences.values.wrapMode===1 ? TextEdit.Wrap : TextEdit.NoWrap
            selectByMouse: true; persistentSelection: true
            readOnly: !root.document || !root.document.editable
            font.family: Design.Theme.monoFont; font.pixelSize: EditorDisplayPreferences.values.fontSize
            padding: 12
            color: Design.Theme.text
            selectionColor: Design.Theme.selected; selectedTextColor: Design.Theme.text
            background: Rectangle { color: Design.Theme.background }
            Item {
                anchors.fill: parent; clip: true
                Repeater {
                    model: languageTools.service ? languageTools.service.diagnostics : []
                    Rectangle {
                        required property var modelData
                        readonly property rect beginRect: { const revision=editor.text; const width=editor.width; const font=editor.font; const height=editor.contentHeight; const wrap=editor.wrapMode; return editor.positionToRectangle(modelData.start) }
                        readonly property rect endRect: { const revision=editor.text; const width=editor.width; const font=editor.font; const height=editor.contentHeight; const wrap=editor.wrapMode; return editor.positionToRectangle(modelData.end) }
                        x: beginRect.x; y: beginRect.y+beginRect.height-2; height: 1
                        width: Math.max(4,beginRect.y===endRect.y ? endRect.x-beginRect.x : editor.width-beginRect.x-12)
                        color: modelData.severity===1 ? Design.Theme.danger : Design.Theme.warning
                    }
                }
            }
            Keys.onPressed: event => {
                if(!languageTools.service)return
                if(event.key===Qt.Key_Tab || event.key===Qt.Key_Backtab){
                    if(languageTools.service.moveSnippet(event.key===Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier) ? -1 : 1))event.accepted=true
                }else if(event.key===Qt.Key_Escape){if(languageTools.service.moveSnippet(0))event.accepted=true}
            }
            onSelectionStartChanged: if(languageTools.service && !root.locatingCursor)snippetCursorTimer.restart()
            onSelectionEndChanged: if(languageTools.service && !root.locatingCursor)snippetCursorTimer.restart()
            onCursorPositionChanged: if (root.document && !root.document.largeFile && !root.locatingCursor) root.document.recordCaret(cursorPosition,cursorPosition)
            onActiveFocusChanged: if (activeFocus) SelectionCoordinator.activate(root)
            onSelectedTextChanged: SelectionCoordinator.changed(root)
        }
    }
    Loader {
        id: largeLoader
        Layout.fillWidth: true; Layout.fillHeight: true
        active: !!root.document && root.document.largeFile
        visible: active
        sourceComponent: Component { LargeFileEditor { document: root.document } }
    }
    WorkbenchConfirmDialog {
        id: decision
        property bool overwrite: false
        destructive: true
        property EditorDocument targetDocument
        title: Design.UiText.get(overwrite ? "覆盖磁盘文件？" : "重新载入磁盘文件？")
        message: overwrite ? "当前编辑内容会写入原路径，缺失文件会重建。" : "磁盘版本将替换当前编辑内容，撤销记录会重置。"
        contextText: targetDocument ? targetDocument.path : ""
        detail: targetDocument ? targetDocument.error : ""
        detailIsError: !!targetDocument && !!targetDocument.error
        primaryText: overwrite ? "覆盖保存" : "重新载入"
        onPrimaryRequested: {
            if (targetDocument && (overwrite ? targetDocument.save(true) : targetDocument.reload())) accept()
        }
    }
}
