pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "NodeDocumentPresentation.js" as Presentation
// 每次只阅读一份执行成果；原文保持可查，批注固定到任务和内容摘要。
Item {
    id: dialog
    required property var controller
    property string releaseId: ""
    property string taskId: ""
    property var document: ({})
    property string failure: ""
    property bool showFiles:true
    property var fileHandler: null
    property bool showExecution: true
    property string memberId: ""
    property var versions: []
    property bool canQuote: false
    property bool contentsOpen: false
    property string noteRequestId: ""
    property var pendingHeading: null
    readonly property string documentKey: taskId + ":" + (document.digest || "")
    readonly property Flickable viewport: body.contentItem as Flickable
    signal versionRequested(string task)
    signal quoteRequested(string reference, string task, string digest)
    function referenceText() {
        return (document.title || "") + " · " + taskId + " · " + (document.digest || "").slice(0, 12)
            + "\n" + prose.selectedText.replace(/\r\n?/g,"\n").split("\n").map(line=>"> "+line).join("\n")
    }
    function locate(item, offset = 0) {
        if(viewport)viewport.contentY=Math.max(0,Math.min(item.mapToItem(documentBody,0,offset).y,viewport.contentHeight-viewport.height))
    }
    function openHeading(name) {pendingHeading={key:documentKey,name:name,attempts:0};headingNavigation.restart()}
    function cancelNavigation(){pendingHeading=null;headingNavigation.stop()}
    onDocumentKeyChanged: {cancelNavigation();noteRequestId="";Qt.callLater(()=>{prose.clearSelection();if(viewport)viewport.contentY=0})}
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
    property bool filesExpanded: false
    property bool notesExpanded: false
    readonly property string displaySource: raw ? (document.source || "") : Presentation.format(document.source || "", text => Design.UiText.get(text))
    signal executionRequested(string task)
    signal refreshRequested()
    onTaskIdChanged: {raw=false;filesExpanded=false;notesExpanded=false;if(quote)quote.clear();if(comment)comment.text="";failure=""}
    Connections {target: dialog.controller.teamRuntime; function onChanged(){ if(dialog.visible)dialog.refreshRequested() }}
    ColumnLayout {
        anchors.fill:parent;spacing:12
        RowLayout {
            Layout.fillWidth:true;spacing:8
            Label {Layout.fillWidth:true;text:Design.UiText.get("节点成果");color:Design.Theme.text;font.pixelSize:14;font.weight:Font.Medium}
            Design.IconButton {iconName:"copy";tooltip:Design.UiText.get("复制文档");onClicked:dialog.controller.copyText(dialog.document.source || "")}
            Design.IconButton {id:options;iconName:"dots";tooltip:Design.UiText.get("文档操作");onClicked:documentMenu.popup(options,0,options.height)}
        }
        Flow {
            Layout.fillWidth:true;spacing:8
            Design.DialogSelect {
                id:versionSelector;width:88;visible:dialog.versions.length>0
                model:dialog.versions.map(v=>"v"+v.revision)
                currentIndex:Math.max(0,dialog.versions.findIndex(v=>v.id===dialog.taskId))
                onModelChanged:Qt.callLater(()=>{versionSelector.currentIndex=Qt.binding(()=>Math.max(0,dialog.versions.findIndex(v=>v.id===dialog.taskId)))})
                Accessible.name:Design.UiText.get("执行轮次")
                onActivated:index=>dialog.versionRequested(dialog.versions[index].id)
            }
            Design.DialogAction {text:Design.UiText.get("目录");enabled:!dialog.raw;onClicked:dialog.contentsOpen=!dialog.contentsOpen}
            Design.DialogAction {
                text:Design.UiText.format("批注 %1",[(dialog.document.annotations || []).length])
                onClicked:{dialog.notesExpanded=!dialog.notesExpanded;if(dialog.notesExpanded){if(prose.selectedText)quote.text=prose.selectedText.slice(0,1000);Qt.callLater(()=>dialog.locate(notes))}}
            }
            Design.DialogAction {visible:dialog.showFiles;text:Design.UiText.format("交付文件 %1",[(dialog.document.outputs?.items || []).length]);onClicked:{dialog.filesExpanded=!dialog.filesExpanded;if(dialog.filesExpanded)Qt.callLater(()=>dialog.locate(files))}}
        }
        Label {visible:!!dialog.failure && !dialog.notesExpanded;Layout.fillWidth:true;text:Design.UiText.error(dialog.failure);color:Design.Theme.warning;wrapMode:Text.Wrap}
        Design.RequirementDocumentContents {visible:dialog.contentsOpen && !dialog.raw;Layout.fillWidth:true;entries:prose.headings;onHeadingRequested:entry=>dialog.openHeading(entry.name)}
        Rectangle {Layout.fillWidth:true;implicitHeight:1;color:Design.Theme.border}
        ScrollView {
            id:body;Layout.fillWidth:true;Layout.fillHeight:true;contentWidth:availableWidth;clip:true
            WheelHandler {target:null;onWheel:event=>{dialog.cancelNavigation();event.accepted=false}}
            ColumnLayout {
                id:documentBody;width:Math.min(body.availableWidth,1156);spacing:12
            Design.ProjectTaskResult { id:prose;onHeadingRequested:name=>dialog.openHeading(name); visible: !dialog.raw; Layout.fillWidth: true;controller: dialog.controller;identity: dialog.taskId + ":" + dialog.document.digest + ":" + dialog.raw;source: dialog.displaySource }
            TextArea {
                visible: dialog.raw; Layout.fillWidth: true; readOnly: true; selectByMouse: true
                text: dialog.document.source || ""; textFormat: TextEdit.PlainText; wrapMode: TextEdit.Wrap
                color: Design.Theme.text; font.family: Design.Theme.monoFont
                background: Rectangle {color: Design.Theme.surface;radius: Design.Theme.controlRadius}
            }
            Rectangle {Layout.fillWidth:true;implicitHeight:1;color:Design.Theme.border}
            ColumnLayout {
                id:files;visible:dialog.showFiles && dialog.filesExpanded;Layout.fillWidth:true;spacing:8
            Repeater {
                model: dialog.document.outputs?.items || []
                delegate: Design.DialogAction {
                    required property var modelData
                    quiet:true; text: Design.UiText.get(modelData.title) + " · " + modelData.file
                    onClicked: {
                        if (dialog.fileHandler) dialog.fileHandler(modelData)
                        else Qt.openUrlExternally(modelData.url)
                    }
                }
            }
            }
            Label { visible: !!dialog.document.outputs?.missing?.length; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("部分引用文件不存在或不在授权目录，未作为交付产物收集。"); color: Design.Theme.warning }
            ColumnLayout {
                id:notes;visible:dialog.notesExpanded;Layout.fillWidth:true;spacing:12
                Label {Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get("批注绑定此执行成果；不会自动发给 Agent 或放行审批。");color:Design.Theme.secondary;font.pixelSize:12}
            Rectangle { Layout.fillWidth: true;implicitHeight: 1;color: Design.Theme.border }
            Label { text: Design.UiText.get("文档批注");color: Design.Theme.text;font.bold: true }
            Repeater {
                model: dialog.document.annotations || []
                delegate: ColumnLayout {
                    required property var modelData
                    Layout.fillWidth: true;spacing: 6
                    Label { visible: !!parent.modelData.quote;Layout.fillWidth: true;textFormat: Text.PlainText;wrapMode: Text.Wrap;text: parent.modelData.quote;color: Design.Theme.secondary }
                    TextArea { Layout.fillWidth: true;readOnly: true;selectByMouse: true;wrapMode: TextEdit.Wrap;textFormat: TextEdit.PlainText;text: parent.modelData.text;color: Design.Theme.text;background: Rectangle {color: Design.Theme.selected;radius: Design.Theme.controlRadius} }
                    Label { text: parent.modelData.createdAt;color: Design.Theme.muted;font.pixelSize: 12 }
                }
            }
            Design.DialogInput { id: quote;onTextChanged:dialog.noteRequestId="";Layout.fillWidth: true;maximumLength: 1000;placeholderText: Design.UiText.get("引用原文（可选，粘贴需要批注的片段）");Accessible.name: placeholderText }
            Design.DialogTextArea { id: comment;onTextChanged:dialog.noteRequestId="";Layout.fillWidth: true;Layout.preferredHeight: 100;placeholderText: Design.UiText.get("批注内容"); Accessible.name: Design.UiText.get("批注内容") }
            Design.DialogAction {
                text: Design.UiText.get("添加批注");enabled: !!comment.text.trim() && comment.text.length<=2000 && dialog.controller.teamRuntime.writable && (!!dialog.releaseId || !!dialog.memberId) && !dialog.document.annotationError
                onClicked: {
                    // 同一请求重试保留标识；批注只写冻结成果，不触发执行或审批。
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
            Label { visible: !!dialog.failure || !!dialog.document.annotationError;Layout.fillWidth: true;wrapMode: Text.Wrap;text: Design.UiText.error(dialog.failure || dialog.document.annotationError);color: Design.Theme.warning }
            }
        }
    }
        RowLayout {
            Layout.fillWidth:true
            Label {Layout.fillWidth:true;text:Design.UiText.get("选中文字后引用到会话，不会自动发送。");color:Design.Theme.secondary;font.pixelSize:12;wrapMode:Text.Wrap}
            Design.DialogAction {text:Design.UiText.get("引用文字到会话");enabled:dialog.canQuote && (!dialog.memberId || dialog.document.canQuote===true) && !dialog.raw && !!prose.selectedText.trim();onClicked:dialog.quoteRequested(dialog.referenceText(),dialog.taskId,dialog.document.digest)}
        }
    }
    Design.ContextMenu {
        id:documentMenu
        Design.ContextMenuItem {text:Design.UiText.get(dialog.raw?"排版阅读":"查看原文");onTriggered:dialog.raw=!dialog.raw}
        Design.ContextMenuItem {visible: dialog.showExecution; enabled: dialog.showExecution; text:Design.UiText.get("查看执行");onTriggered:{dialog.executionRequested(dialog.taskId)}}
    }
}
