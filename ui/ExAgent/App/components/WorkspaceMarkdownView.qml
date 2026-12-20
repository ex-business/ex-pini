pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

// 源码和预览共享同一文档，不经保存或复制文件来实现联动。
ColumnLayout {
    id: root
    required property WorkspaceController workspace
    required property QtObject controller
    readonly property bool codeActionsAvailable: root.viewMode !== 2 && !!sourceLoader.item && !!sourceLoader.item.showCodeActions
    function showCodeActions(anchor) { if (sourceLoader.item && sourceLoader.item.showCodeActions) sourceLoader.item.showCodeActions(anchor) }
    function togglePreview() { viewMode=viewMode===2 ? 1 : 2 }
    property int viewMode: 2 // 1 源码、2 预览、3 联动。
    property bool syncing: false
    function synchronize(target, line, fraction) {
        if(viewMode!==3 || syncing || !target)return
        syncing=true;target.scrollToSourceLine(line,fraction)
        Qt.callLater(()=>Qt.callLater(()=>{root.syncing=false}))
    }
    spacing: 0
    // 模式入口由文件浏览器托管，不占正文滚动区域。只有选择联动才同时加载两个视图。
    readonly property Component modeSelector: Component {
        Design.DialogAction {
            id: selector
            readonly property string modeLabel: Design.UiText.get(root.viewMode === 2 ? "预览" : root.viewMode === 1 ? "源码" : "联动")
            text: modeLabel + "  ⌄"
            Accessible.name: modeLabel
            onClicked: modes.popup(selector, 0, selector.height)
            Design.ContextMenu {
                id: modes
                implicitWidth: 160
                Design.ContextMenuItem { text: Design.UiText.get("预览"); iconName: root.viewMode === 2 ? "check" : ""; onTriggered: root.viewMode = 2 }
                Design.ContextMenuItem { text: Design.UiText.get("源码"); iconName: root.viewMode === 1 ? "check" : ""; onTriggered: root.viewMode = 1 }
                Design.ContextMenuItem { text: Design.UiText.get("联动"); iconName: root.viewMode === 3 ? "check" : ""; onTriggered: root.viewMode = 3 }
            }
        }
    }
    Design.DialogAction {
        Layout.margins: 8
        visible: !!root.workspace.document && !root.workspace.document.editable && root.workspace.document.state === EditorDocument.Conflict
        text: Design.UiText.get("重新载入")
        onClicked: root.workspace.document.reload()
    }
    Design.ConversationReadingArea.PaneSplit {
        clip: true
        Layout.fillWidth: true; Layout.fillHeight: true
        Loader {
            id: sourceLoader
            // 预览模式不创建隐藏的编辑器，草稿仍由文档模型保管。
            active: root.viewMode!==2
            visible: active
            SplitView.preferredWidth: root.width/2; SplitView.preferredHeight: root.height/2
            SplitView.minimumWidth: 160; SplitView.minimumHeight: 100
            sourceComponent: root.workspace.document ? editable : readOnly
            Component { id: editable; Design.WorkspaceEditor { objectName: "workspaceMarkdownSource"; document: root.workspace.document; showPreviewAction: false; onSourceViewportChanged: (line,fraction)=>root.synchronize(markdownPreview,line,fraction) } }
            Component { id: readOnly; Design.WorkspaceTextPreview { workspace: root.workspace; controller: root.controller; markdown: false } }
        }
        Design.WorkspaceTextPreview {
            id: markdownPreview
            onSourceViewportChanged: (line,fraction)=>root.synchronize(sourceLoader.item,line,fraction)
            // 显式锚点导航不能被上一轮滚动联动的防重入保护吞掉。
            onAnchorLocated: line => { root.syncing=true; if(sourceLoader.item)sourceLoader.item.scrollToSourceLine(line,0);Qt.callLater(()=>Qt.callLater(()=>{root.syncing=false})) }
            onLayoutReady: { if(sourceLoader.item && sourceLoader.item.sourceLocation){const at=sourceLoader.item.sourceLocation();root.synchronize(markdownPreview,at.line,at.fraction)} }
            visible: root.viewMode!==1
            workspace: root.workspace; controller: root.controller; markdown: true
            SplitView.fillWidth: true; SplitView.fillHeight: true
            SplitView.minimumWidth: 160; SplitView.minimumHeight: 100
        }
    }
}
