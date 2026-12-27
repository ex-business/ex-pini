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
    readonly property WorkspacePdfAnnotations notes: workspace.pdfAnnotations
    property int page: 0
    property real zoom: 1
    property int annotationMode: 0 // 0浏览、1区域标记、2便笺。
    property int panelMode: 0 // 0隐藏、1搜索、2批注。
    property int searchIndex: -1
    property bool showText: false
    property int navigationSerial: 0
    onNotesChanged: { ++navigationSerial;annotationMode=0;if(noteDialog)noteDialog.close();if(deleteConfirm)deleteConfirm.close();if(exportDialog)exportDialog.close() }
    spacing: 6
    WorkspaceViewerData {
        id: fileData; filePath: root.workspace.rootPath+"/"+root.workspace.activePath;rootPath: root.workspace.rootPath
        onChanged: if(state===WorkspaceViewerData.Ready){root.page=0;readPdfText(0)}
    }
    WorkspacePdfSearch {id:search;objectName:"pdfSearch";token:fileData.content.token||"";onChanged:if(!searching){root.searchIndex=results.length?0:-1;if(root.searchIndex>=0)root.openResult(root.searchIndex)}}
    Binding {target:root.notes;property:"pdfHash";value:fileData.content.sha256||"";when:!!root.notes}
    Binding {target:root.notes;property:"pageCount";value:fileData.content.pageCount||0;when:!!root.notes}
    onPageChanged: {++navigationSerial;fileData.readPdfText(page);canvas.contentX=0;canvas.contentY=0}
    function openResult(index){
        if(index<0 || index>=search.results.length)return
        const result=search.results[index],token=fileData.content.token
        searchIndex=index;page=result.page
        const serial=++navigationSerial
        Qt.callLater(()=>{if(serial!==navigationSerial || token!==fileData.content.token)return;const bounds=result.bounds;if(bounds.length)canvas.contentY=Math.max(0,Math.min(canvas.contentHeight-canvas.height,bounds[0].y*pageImage.height-32))})
    }
    function openAnnotation(note){
        page=note.page;const serial=++navigationSerial,owner=notes
        Qt.callLater(()=>{if(serial===navigationSerial && owner===notes)canvas.contentY=Math.max(0,Math.min(canvas.contentHeight-canvas.height,note.y*pageImage.height-32))})
    }
    function compose(page,kind,x,y,width,height,text,id){noteDialog.targetNotes=notes;noteDialog.targetPage=page;noteDialog.kind=kind;noteDialog.xValue=x;noteDialog.yValue=y;noteDialog.wValue=width;noteDialog.hValue=height;noteDialog.noteId=id||"";noteDialog.version=notes?notes.revision:0;noteText.text=text||"";noteDialog.open()}
    RowLayout {
        Layout.fillWidth:true;Layout.margins:10;spacing:6
        Design.IconButton {iconName:"back";tooltip:Design.UiText.get("上一页");enabled:root.page>0;onClicked:root.page--}
        Design.DialogInput {id:pageNumber;text:String(root.page+1);Layout.preferredWidth:52;validator:IntValidator {bottom:1;top:fileData.content.pageCount||1} onAccepted:root.page=Math.max(0,Math.min((fileData.content.pageCount||1)-1,Number(text)-1))}
        Text {text:"/ "+(fileData.content.pageCount||0);color:Design.Theme.secondary}
        Design.IconButton {iconName:"right";tooltip:Design.UiText.get("下一页");enabled:root.page+1<(fileData.content.pageCount||0);onClicked:root.page++}
        Item {Layout.fillWidth:true}
        Design.IconButton {iconName:"minus";tooltip:Design.UiText.get("缩小");onClicked:root.zoom=Math.max(.25,root.zoom-.25)}
        Design.DialogAction {visible:root.width>500;text:Math.round(root.zoom*100)+"%";quiet:true;onClicked:root.zoom=1}
        Design.IconButton {iconName:"plus";tooltip:Design.UiText.get("放大");onClicked:root.zoom=Math.min(4,root.zoom+.25)}
        Design.DialogAction {text:Design.UiText.get("文字");quiet:true;onClicked:root.showText=!root.showText}
    }
    RowLayout {
        Layout.fillWidth:true;Layout.leftMargin:10;Layout.rightMargin:10;spacing:6
        Design.DialogInput {id:query;objectName:"pdfSearchInput";Layout.fillWidth:true;placeholderText:Design.UiText.get("跨页搜索文字");onAccepted:{root.panelMode=1;search.search(text)}}
        Design.DialogAction {text:Design.UiText.get(search.searching?"取消":"搜索");onClicked:{root.panelMode=1;if(search.searching)search.cancel();else search.search(query.text)}}
        Design.IconButton {iconName:"back";tooltip:Design.UiText.get("上一结果");enabled:root.searchIndex>0;onClicked:root.openResult(root.searchIndex-1)}
        Design.IconButton {iconName:"right";tooltip:Design.UiText.get("下一结果");enabled:root.searchIndex+1<search.results.length;onClicked:root.openResult(root.searchIndex+1)}
    }
    RowLayout {
        Layout.fillWidth:true;Layout.leftMargin:10;Layout.rightMargin:10;spacing:6
        Design.DialogAction {text:Design.UiText.get("浏览");primary:root.annotationMode===0;onClicked:root.annotationMode=0}
        Design.DialogAction {text:Design.UiText.get("区域标记");primary:root.annotationMode===1;enabled:!!root.notes && root.notes.editable;onClicked:root.annotationMode=1}
        Design.DialogAction {text:Design.UiText.get("便笺");primary:root.annotationMode===2;enabled:!!root.notes && root.notes.editable;onClicked:root.annotationMode=2}
        Item {Layout.fillWidth:true}
        Design.DialogAction {text:Design.UiText.get("批注")+" "+(root.notes?root.notes.annotations.length:0);onClicked:root.panelMode=root.panelMode===2?0:2}
        Design.DialogAction {text:Design.UiText.get(root.notes && root.notes.exporting?"正在导出…":"导出副本…");enabled:!!root.notes && root.notes.canExport && root.notes.editable;onClicked:{exportDialog.targetNotes=root.notes;exportPath.text=root.workspace.activePath.replace(/\.pdf$/i,"")+"-annotated.pdf";exportDialog.open()}}
    }
    Design.StructuredDocumentToolbar {Layout.fillWidth:true;document:root.notes?root.notes.document:null;busy:!!root.notes && root.notes.exporting}
    Text {Layout.fillWidth:true;Layout.leftMargin:10;Layout.rightMargin:10;text:Design.UiText.get("批注保存到独立文件；导出创建带批注PDF副本，保留原PDF。");font.pixelSize:Design.Theme.compactSize;color:Design.Theme.secondary;wrapMode:Text.Wrap}
    Text {visible:!!text;Layout.fillWidth:true;Layout.leftMargin:10;Layout.rightMargin:10;text:Design.UiText.get(root.notes && root.notes.error && (!root.notes.document || !root.notes.document.error)?root.notes.error:search.searching?"正在跨页搜索…":search.message);textFormat:Text.PlainText;color:Design.Theme.warning;wrapMode:Text.Wrap}
    Text {visible:!!root.notes && !!root.notes.exportedPath;Layout.fillWidth:true;Layout.leftMargin:10;Layout.rightMargin:10;text:root.notes?root.notes.exportedPath:"";textFormat:Text.PlainText;color:Design.Theme.accent;elide:Text.ElideMiddle;MouseArea {anchors.fill:parent;cursorShape:Qt.PointingHandCursor;onClicked:if(root.notes)root.workspace.open(root.notes.exportedPath)}}
    Design.WorkspaceViewerStatus {model:fileData;Layout.fillWidth:true;Layout.margins:visible?16:0}
    Design.ConversationReadingArea.PaneSplit {
        Layout.fillWidth:true;Layout.fillHeight:true;visible:fileData.state===WorkspaceViewerData.Ready
        Design.ConversationReadingArea.PaneSplit {
            orientation:Qt.Vertical;SplitView.fillWidth:true;SplitView.fillHeight:true
            Flickable {
                id:canvas;objectName:"pdfPageCanvas";SplitView.fillHeight:true;clip:true;boundsBehavior:Flickable.StopAtBounds
                contentWidth:pageImage.width;contentHeight:pageImage.height
                readonly property var dimensions:(fileData.content.pages||[])[root.page]||{width:612,height:792}
                Image {
                    id:pageImage;objectName:"pdfPageImage"
                    width:Math.max(1,canvas.width-24)*root.zoom;height:width*canvas.dimensions.height/Math.max(1,canvas.dimensions.width)
                    source:fileData.content.token?"image://workspace-pdf/"+fileData.content.token+"/"+root.page:""
                    sourceSize.width:Math.min(4096,Math.round(width*Screen.devicePixelRatio));sourceSize.height:Math.min(4096,Math.round(height*Screen.devicePixelRatio))
                    asynchronous:true;retainWhileLoading:true;cache:false;fillMode:Image.PreserveAspectFit
                    Repeater {
                        model:root.notes?root.notes.annotations.filter(a=>a.page===root.page):[]
                        delegate:Rectangle {
                            id:annotation
                            required property var modelData
                            x:modelData.x*pageImage.width;y:modelData.y*pageImage.height;width:modelData.width*pageImage.width;height:modelData.height*pageImage.height
                            color:modelData.kind===1?Qt.alpha(Design.Theme.warning, 0.27):Qt.alpha(Design.Theme.accent, 0.27);border.color:modelData.kind===1?Design.Theme.warning:Design.Theme.accent;radius:modelData.kind===2?4:0
                            ToolTip.visible:annotationHover.hovered;ToolTip.text:modelData.text
                            HoverHandler {id:annotationHover;cursorShape:root.annotationMode===0?Qt.PointingHandCursor:Qt.CrossCursor}
                            TapHandler {enabled:root.annotationMode===0;onTapped:root.compose(annotation.modelData.page,annotation.modelData.kind,annotation.modelData.x,annotation.modelData.y,annotation.modelData.width,annotation.modelData.height,annotation.modelData.text,annotation.modelData.id)}
                        }
                    }
                    Repeater {
                        model:root.searchIndex>=0 && search.results[root.searchIndex] && search.results[root.searchIndex].page===root.page?search.results[root.searchIndex].bounds:[]
                        delegate:Rectangle {required property var modelData;x:modelData.x*pageImage.width;y:modelData.y*pageImage.height;width:Math.max(2,modelData.width*pageImage.width);height:Math.max(2,modelData.height*pageImage.height);color:Qt.alpha(Design.Theme.warning, 0.33);border.color:Design.Theme.warning}
                    }
                    Rectangle {visible:drawing.pressed && root.annotationMode===1;x:Math.min(drawing.startX,drawing.currentX);y:Math.min(drawing.startY,drawing.currentY);width:Math.abs(drawing.currentX-drawing.startX);height:Math.abs(drawing.currentY-drawing.startY);color:Qt.alpha(Design.Theme.warning, 0.27);border.color:Design.Theme.warning}
                    MouseArea {
                        id:drawing;anchors.fill:parent;enabled:root.annotationMode>0 && !!root.notes && root.notes.editable && pageImage.status===Image.Ready;cursorShape:Qt.CrossCursor
                        property real startX:0;property real startY:0;property real currentX:0;property real currentY:0
                        onPressed:mouse=>{startX=currentX=mouse.x;startY=currentY=mouse.y}
                        onPositionChanged:mouse=>{currentX=Math.max(0,Math.min(width,mouse.x));currentY=Math.max(0,Math.min(height,mouse.y))}
                        onReleased:mouse=>{
                            if(root.annotationMode===1 && Math.abs(currentX-startX)>=4 && Math.abs(currentY-startY)>=4)root.compose(root.page,1,Math.min(startX,currentX)/width,Math.min(startY,currentY)/height,Math.abs(currentX-startX)/width,Math.abs(currentY-startY)/height,"","")
                            else if(root.annotationMode===2)root.compose(root.page,2,Math.max(0,Math.min(.96,mouse.x/width)),Math.max(0,Math.min(.96,mouse.y/height)),.04,.04,"","")
                        }
                    }
                }
                ScrollBar.vertical:ScrollBar {width:6}
                ScrollBar.horizontal:ScrollBar {height:6}
            }
            ScrollView {visible:root.showText;SplitView.preferredHeight:180;SplitView.minimumHeight:visible?80:0;TextArea {text:fileData.pageText;textFormat:TextEdit.PlainText;readOnly:true;selectByMouse:true;wrapMode:TextEdit.Wrap;color:Design.Theme.text;background:Rectangle {color:Design.Theme.surface}}}
        }
        ColumnLayout {
            visible:root.panelMode!==0;SplitView.preferredWidth:270;SplitView.preferredHeight:180;SplitView.minimumWidth:visible?180:0;SplitView.minimumHeight:visible?100:0
            RowLayout {Layout.fillWidth:true;Layout.margins:8;Text {text:Design.UiText.get(root.panelMode===1?"搜索结果":"批注");color:Design.Theme.text;Layout.fillWidth:true}Design.IconButton {iconName:"close";tooltip:Design.UiText.get("关闭");onClicked:root.panelMode=0}}
            ListView {
                Layout.fillWidth:true;Layout.fillHeight:true;clip:true;spacing:4
                model:root.panelMode===1?search.results:root.notes?root.notes.annotations:[]
                ScrollBar.vertical:ScrollBar {width:6}
                delegate:ItemDelegate {
                    id:entry;required property var modelData;required property int index;width:ListView.view?ListView.view.width:0
                    implicitHeight:Math.max(52,description.implicitHeight+20)
                    contentItem:Text {id:description;text:(entry.modelData.page+1)+" · "+(entry.modelData.text||Design.UiText.get("区域标记"));textFormat:Text.PlainText;color:Design.Theme.text;wrapMode:Text.Wrap;maximumLineCount:3;elide:Text.ElideRight;font.pixelSize:Design.Theme.captionSize}
                    onClicked:if(root.panelMode===1)root.openResult(index);else{root.openAnnotation(modelData);root.compose(modelData.page,modelData.kind,modelData.x,modelData.y,modelData.width,modelData.height,modelData.text,modelData.id)}
                }
            }
        }
    }
    // 弹框不参与正文布局，弹出时统一以Overlay为视觉父项。
    Item {
        visible: false
    Design.WorkbenchDialog {
        id:noteDialog;property WorkspacePdfAnnotations targetNotes;parent:Overlay.overlay;x:(parent.width-width)/2;y:(parent.height-height)/2;modal:true;title:Design.UiText.get(noteId?"编辑批注":"添加批注");standardButtons:Dialog.NoButton
        property int targetPage:0;property int kind:1;property real xValue:0;property real yValue:0;property real wValue:.1;property real hValue:.05;property string noteId:"";property int version:0
        contentItem:ColumnLayout {
            spacing:12
            Design.DialogTextArea {id:noteText;objectName:"pdfAnnotationInput";Layout.fillWidth:true;Layout.preferredHeight:160;placeholderText:Design.UiText.get("批注内容（可留空）")}
            Text {visible:!!root.notes && !!root.notes.error;text:root.notes?Design.UiText.get(root.notes.error):"";Layout.fillWidth:true;wrapMode:Text.Wrap;color:Design.Theme.warning}
            Design.WorkbenchDialogActions {
                Layout.fillWidth:true;primaryText:"应用修改";primaryEnabled:!!root.notes && root.notes.editable && noteText.text.length<=8192;secondaryText:noteDialog.noteId?"删除":"";secondaryDestructive:true
                onCancelled:noteDialog.close()
                onSecondaryRequested:{deleteConfirm.targetNotes=noteDialog.targetNotes;deleteConfirm.noteId=noteDialog.noteId;deleteConfirm.version=noteDialog.version;deleteConfirm.open()}
                onPrimaryRequested:if(noteDialog.targetNotes && noteDialog.targetNotes===root.notes && noteDialog.targetNotes.revision===noteDialog.version && (noteDialog.noteId?root.notes.edit(noteDialog.noteId,noteText.text,noteDialog.version):root.notes.add(noteDialog.targetPage,noteDialog.kind,noteDialog.xValue,noteDialog.yValue,noteDialog.wValue,noteDialog.hValue,noteText.text)))noteDialog.close()
            }
        }
    }
    Design.WorkbenchConfirmDialog {id:deleteConfirm;property WorkspacePdfAnnotations targetNotes;property string noteId:"";property int version:0;title:Design.UiText.get("删除批注？");message:Design.UiText.get("删除后可通过撤销恢复。");destructive:true;primaryText:"删除";onPrimaryRequested:if(targetNotes && targetNotes===root.notes && targetNotes.remove(noteId,version)){accept();noteDialog.close()}}
    Design.WorkbenchDialog {
        id:exportDialog;property WorkspacePdfAnnotations targetNotes;parent:Overlay.overlay;x:(parent.width-width)/2;y:(parent.height-height)/2;modal:true;title:Design.UiText.get("导出带批注副本");standardButtons:Dialog.NoButton
        contentItem:ColumnLayout {
            spacing:12
            Design.DialogInput {id:exportPath;objectName:"pdfExportPath";Layout.fillWidth:true;placeholderText:Design.UiText.get("工作区内的新PDF相对路径")}
            Text {visible:!!root.notes && !!root.notes.error;text:root.notes?Design.UiText.get(root.notes.error):"";Layout.fillWidth:true;wrapMode:Text.Wrap;color:Design.Theme.warning}
            Design.WorkbenchDialogActions {Layout.fillWidth:true;primaryText:"导出";primaryEnabled:!!exportPath.text.trim();onCancelled:exportDialog.close();onPrimaryRequested:{if(exportDialog.targetNotes && exportDialog.targetNotes===root.notes){exportDialog.targetNotes.exportCopy(exportPath.text);if(exportDialog.targetNotes.exporting)exportDialog.close()}}}
        }
    }
    }
}
