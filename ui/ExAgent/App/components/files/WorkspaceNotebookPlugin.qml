pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
ColumnLayout {
    id: root
    required property WorkspaceController workspace
    required property QtObject controller
    readonly property WorkspaceNotebookDocument notebook: workspace.notebookDocument
    readonly property NotebookKernel kernel: notebook?notebook.kernel:null
    property int menuCell: -1
    spacing: 6
    onNotebookChanged: { if(cellEditor)cellEditor.close();if(kernelSetup)kernelSetup.close();if(removeConfirm)removeConfirm.close();if(restartConfirm)restartConfirm.close();menuCell=-1 }
    function editCell(index){if(!notebook || !notebook.editable)return;cellEditor.targetNotebook=notebook;cellEditor.cell=index;cellEditor.version=notebook.revision;cellEditor.kind=notebook.cellKind(index);cellSource.text=notebook.cellSource(index);cellEditor.open()}
    RowLayout {
        Layout.fillWidth: true; Layout.margins: 10; spacing: 8
        Text { text: "Jupyter"; font.bold: true; color: Design.Theme.text }
        Design.SelectableText {
            id: kernelStatus
            Layout.fillWidth: true; clip: true; textFormat: TextEdit.PlainText; wrapMode: TextEdit.NoWrap; font.pixelSize: Design.Theme.captionSize
            text: Design.UiText.get(!root.kernel || root.kernel.state===0?"内核未连接":root.kernel.state===1?"内核连接中…":root.kernel.state===2?"内核就绪":root.kernel.state===3?"正在执行单元格…":root.kernel.state===5?"正在停止内核…":"内核连接失败")
            color: Design.Theme.secondary
            Design.ExecutionIndicator { anchors.fill: parent; label: kernelStatus; running: !!root.kernel && (root.kernel.state===1 || root.kernel.state===3 || root.kernel.state===5) }
        }
        Design.DialogAction { text: Design.UiText.get("中断"); visible: !!root.kernel && root.kernel.state===3; onClicked: root.kernel.interrupt() }
        Design.DialogAction { text: Design.UiText.get(root.kernel && root.kernel.state===2?"内核设置":"连接内核"); enabled: !!root.notebook && root.notebook.document.editable; onClicked: {kernelSetup.targetKernel=root.kernel;pythonPath.text=root.kernel.python;kernelName.text=root.kernel.kernelName;kernelSetup.open()} }
        Design.IconButton { iconName: "more"; tooltip: Design.UiText.get("Notebook操作"); enabled: !!root.notebook; onClicked: notebookMenu.popup() }
    }
    Design.StructuredDocumentToolbar { Layout.fillWidth: true; document: root.notebook?root.notebook.document:null; busy: !!root.kernel && (root.kernel.state===1 || root.kernel.state===3 || root.kernel.state===5) }
    Text { visible: !!text; Layout.fillWidth: true; Layout.leftMargin: 10; Layout.rightMargin: 10; text: Design.UiText.get(root.kernel && root.kernel.error?root.kernel.error:root.notebook && !root.notebook.document.error?root.notebook.error:""); textFormat: Text.PlainText; color: Design.Theme.warning; wrapMode: Text.Wrap }
    ListView {
        id: list; objectName: "notebookCells"
        Layout.fillWidth: true; Layout.fillHeight: true; clip: true; spacing: 16; reuseItems: true; cacheBuffer: height
        model: root.notebook?root.notebook.cells:null
        ScrollBar.vertical: ScrollBar {width:6}
        delegate: ColumnLayout {
            id: cell
            required property var cellData
            required property int index
            width: list.width-24; x: 12; spacing: 8
            RowLayout {
                Layout.fillWidth: true; spacing: 8
                Text { text: cell.cellData.kind===1?"In ["+(cell.cellData.execution===null?" ":cell.cellData.execution)+"]":cell.cellData.kind===2?"Markdown":"Raw"; color: Design.Theme.secondary; font.pixelSize: Design.Theme.compactSize; Layout.fillWidth: true }
                Design.DialogAction { text: Design.UiText.get("运行"); quiet: true; visible: cell.cellData.kind===1; enabled: !!root.notebook && root.notebook.editable && !!root.kernel && root.kernel.state===2; onClicked: root.notebook.runCell(cell.index) }
                Design.DialogAction { text: Design.UiText.get("编辑"); quiet: true; enabled: !!root.notebook && root.notebook.editable; onClicked: root.editCell(cell.index) }
                Design.IconButton { iconName: "more"; implicitWidth: 28; tooltip: Design.UiText.get("单元格操作"); onClicked: {root.menuCell=cell.index;cellMenu.popup()} }
            }
            Loader { Layout.fillWidth: true; sourceComponent: cell.cellData.kind===2?prose:code }
            Component { id: code; Design.CodeBlock { fileWorkspace:root.workspace; width:cell.width; code:cell.cellData.source; language:cell.cellData.kind===1?cell.cellData.language:"text";controller:root.controller;maximumCodeHeight:420;blockIndex:cell.index } }
            Component {
                id: prose
                ColumnLayout {
                    width: cell.width
                    WorkspaceMarkdownModel { id: markdown; source:cell.cellData.source;filePath:root.workspace.rootPath+"/"+root.workspace.activePath;rootPath:root.workspace.rootPath;previewWidth:Math.floor(cell.width);dark:Design.Theme.dark }
                    Repeater {
                        model:markdown.blocks
                        delegate: Loader {
                            id: blockSlot; required property var modelData;Layout.fillWidth:true
                            sourceComponent:modelData.kind===1?fenced:text
                            Component {id:fenced;Design.CodeBlock {fileWorkspace:root.workspace;width:cell.width;code:blockSlot.modelData.text;language:blockSlot.modelData.language;controller:root.controller;maximumCodeHeight:420;blockIndex:cell.index}}
                            Component {id:text;Design.MarkdownText {id:paragraph;width:cell.width;block:blockSlot.modelData;suppliedPresentation:blockSlot.modelData;selectionView:list;preparation:Design.ProsePreparation {slot:paragraph;source:""} onLinkActivated:link=>root.workspace.openLink(link,root.workspace.rootPath+"/"+root.workspace.activePath)}}
                        }
                    }
                }
            }
            Repeater {
                model:cell.cellData.outputs
                delegate:Loader {
                    id:output;required property var modelData;Layout.fillWidth:true
                    sourceComponent:modelData.kind===2?picture:plain
                    Component {id:picture;Image {width:cell.width;height:Math.min(480,sourceSize.height>0?width*sourceSize.height/sourceSize.width:200);source:output.modelData.url;asynchronous:true;fillMode:Image.PreserveAspectFit;sourceSize.width:1280;sourceSize.height:960}}
                    Component {id:plain;TextArea {width:cell.width;text:output.modelData.kind===3?Design.UiText.get(output.modelData.text):output.modelData.text;textFormat:TextEdit.PlainText;readOnly:true;selectByMouse:true;wrapMode:TextEdit.Wrap;font.family:Design.Theme.monoFont;color:Design.Theme.text;background:Rectangle {radius: Design.Theme.messageRadius;color:Design.Theme.surface}}}
                }
            }
            TextArea {
                visible: !!root.notebook && root.notebook.runningCell===cell.index
                Layout.fillWidth: true;Layout.maximumHeight:240
                text:root.notebook?root.notebook.runtimeText:"";readOnly:true;selectByMouse:true;textFormat:TextEdit.PlainText;wrapMode:TextEdit.Wrap;font.family:Design.Theme.monoFont;color:Design.Theme.text;background:Rectangle {radius: Design.Theme.messageRadius;color:Design.Theme.surface}
            }
            Rectangle {Layout.fillWidth:true;implicitHeight:1;color:Design.Theme.border}
        }
    }
    Design.ContextMenu {
        id: notebookMenu
        Design.ContextMenuItem { text:Design.UiText.get("新增代码单元格");enabled:!!root.notebook && root.notebook.editable;onTriggered:root.notebook.appendCell(1) }
        Design.ContextMenuItem { text:Design.UiText.get("新增Markdown单元格");enabled:!!root.notebook && root.notebook.editable;onTriggered:root.notebook.appendCell(2) }
        Design.ContextMenuItem { iconName: "refresh"; text:Design.UiText.get("重启内核…");enabled:!!root.kernel && root.kernel.state===2;onTriggered:{restartConfirm.targetKernel=root.kernel;restartConfirm.open()} }
        Design.ContextMenuItem { text:Design.UiText.get("停止内核");enabled:!!root.kernel && root.kernel.state!==0 && root.kernel.state!==4;onTriggered:root.kernel.shutdown() }
        Design.ContextMenuItem { iconName: "copy"; text:Design.UiText.get("复制本次运行输出");enabled:!!root.notebook;onTriggered:root.controller.copyText(root.notebook.outputJson()) }
    }
    Design.ContextMenu {
        id:cellMenu
        Design.ContextMenuItem { iconName: "copy"; text:Design.UiText.get("复制");onTriggered:if(root.notebook)root.controller.copyText(root.notebook.cellSource(root.menuCell)) }
        Design.ContextMenuItem { text:Design.UiText.get("上移");enabled:!!root.notebook && root.notebook.editable && root.menuCell>0;onTriggered:root.notebook.moveCell(root.menuCell,-1) }
        Design.ContextMenuItem { text:Design.UiText.get("下移");enabled:!!root.notebook && root.notebook.editable && root.menuCell+1<root.notebook.cellCount;onTriggered:root.notebook.moveCell(root.menuCell,1) }
        Design.ContextMenuItem { text:Design.UiText.get("清空输出");enabled:!!root.notebook && root.notebook.editable && root.notebook.cellKind(root.menuCell)===1;onTriggered:root.notebook.clearOutputs(root.menuCell) }
        Design.ContextMenuItem { iconName: "trash"; text:Design.UiText.get("删除单元格…");destructive:true;enabled:!!root.notebook && root.notebook.editable;onTriggered:{removeConfirm.targetNotebook=root.notebook;removeConfirm.version=root.notebook.revision;removeConfirm.cell=root.menuCell;removeConfirm.open()} }
    }
    // 弹框不参与正文布局，弹出时统一以Overlay为视觉父项。
    Item {
        visible: false
    Design.WorkbenchConfirmDialog {
        id:removeConfirm;property WorkspaceNotebookDocument targetNotebook;property int version:0;property int cell:-1
        title:Design.UiText.get("删除单元格？");message:Design.UiText.get("删除后可通过撤销恢复，保存前不会改写磁盘。");destructive:true;primaryText:"删除"
        onPrimaryRequested:if(targetNotebook && targetNotebook===root.notebook && targetNotebook.revision===version && targetNotebook.removeCell(cell))accept()
    }
    Design.WorkbenchConfirmDialog { id:restartConfirm;property NotebookKernel targetKernel;title:Design.UiText.get("重启内核？");message:Design.UiText.get("内核中的变量将清空，已保存的单元格和输出保留。");destructive:true;primaryText:"重启";onPrimaryRequested:{if(targetKernel && targetKernel===root.kernel)targetKernel.restart();accept()} }
    Design.WorkbenchDialog {
        id:kernelSetup;property NotebookKernel targetKernel;parent:Overlay.overlay;x:(parent.width-width)/2;y:(parent.height-height)/2;modal:true;title:Design.UiText.get("Notebook内核");standardButtons:Dialog.NoButton
        contentItem:ColumnLayout {
            spacing:12
            Text {Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get("选择已安装jupyter_client和内核的Python环境。运行代码使用本机权限，不会随打开文件自动执行。");color:Design.Theme.secondary}
            Design.DialogInput {id:pythonPath;objectName:"notebookPythonPath";Layout.fillWidth:true;placeholderText:Design.UiText.get("Python可执行文件绝对路径")}
            Design.DialogInput {id:kernelName;Layout.fillWidth:true;placeholderText:"python3"}
            Text {Layout.fillWidth:true;wrapMode:Text.Wrap;text:root.notebook?root.notebook.document.path:"";textFormat:Text.PlainText;color:Design.Theme.secondary}
            Text {visible:!!root.kernel && !!root.kernel.error;Layout.fillWidth:true;wrapMode:Text.Wrap;text:root.kernel?Design.UiText.get(root.kernel.error):"";color:Design.Theme.warning}
            Design.WorkbenchDialogActions {Layout.fillWidth:true;primaryText:"连接";primaryEnabled:!!root.kernel && (root.kernel.state===0 || root.kernel.state===4);secondaryText:root.kernel && root.kernel.state===2?"停止内核":"";onCancelled:kernelSetup.close();onSecondaryRequested:root.kernel.shutdown();onPrimaryRequested:if(kernelSetup.targetKernel && kernelSetup.targetKernel===root.kernel && kernelSetup.targetKernel.configure(pythonPath.text,kernelName.text) && kernelSetup.targetKernel.start())kernelSetup.close()}
        }
    }
    Design.WorkbenchDialog {
        id:cellEditor;property WorkspaceNotebookDocument targetNotebook;property int cell:-1;property int version:0;property int kind:1
        parent:Overlay.overlay;x:(parent.width-width)/2;y:(parent.height-height)/2;modal:true;sizeClass:Design.WorkbenchDialog.Wide;title:Design.UiText.get("编辑单元格");standardButtons:Dialog.NoButton
        contentItem:ColumnLayout {
            spacing:12
            RowLayout {
                Design.DialogAction {text:"Code";primary:cellEditor.kind===1;onClicked:cellEditor.kind=1}
                Design.DialogAction {text:"Markdown";primary:cellEditor.kind===2;onClicked:cellEditor.kind=2}
                Design.DialogAction {text:"Raw";primary:cellEditor.kind===3;onClicked:cellEditor.kind=3}
            }
            ScrollView {Layout.fillWidth:true;Layout.preferredHeight:300;clip:true;TextArea {id:cellSource;objectName:"notebookCellInput";textFormat:TextEdit.PlainText;wrapMode:TextEdit.NoWrap;selectByMouse:true;font.family:Design.Theme.monoFont;color:Design.Theme.text;background:Rectangle {radius: Design.Theme.messageRadius;color:Design.Theme.surface;border.color:Design.Theme.border}}}
            Text {visible:!!root.notebook && !!root.notebook.error;Layout.fillWidth:true;wrapMode:Text.Wrap;text:root.notebook?Design.UiText.get(root.notebook.error):"";color:Design.Theme.warning}
            Design.WorkbenchDialogActions {Layout.fillWidth:true;primaryText:"应用修改";onCancelled:cellEditor.close();onPrimaryRequested:if(cellEditor.targetNotebook && cellEditor.targetNotebook===root.notebook && cellEditor.targetNotebook.editCell(cellEditor.cell,cellEditor.kind,cellSource.text,cellEditor.version))cellEditor.close()}
        }
    }
    }
}
