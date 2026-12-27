pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
ColumnLayout {
    id: root
    required property TaskRemote remote
    property var translate: value=>Design.UiText.get(String(value||""))
    required property QtObject chat
    property int selectedFile: -1
    property string notice: ""
    readonly property var file: remote.section===6 && selectedFile>=0 ? remote.rows[selectedFile] : null
    spacing: 10
    TaskReviewDraft { id: draft }
    Design.WorkbenchConfirmDialog {
        id:threadConfirm;parent:Overlay.overlay;onOpened:detail="";property string version:"";property string threadId:"";property bool resolved:true
        title:resolved?"确认解决线程？":"确认恢复线程？";message:"将更新GitHub审查线程，发送前重新核对归属、权限和PR版本。";contextText:(root.remote.item.url||"")+"\n"+threadId
        onPrimaryRequested:if(root.remote.resolveThread(version,threadId,resolved))accept();else detail="线程权限、状态或PR版本已变化。"
    }
    Design.WorkbenchConfirmDialog {
        id:rerunConfirm;parent:Overlay.overlay;onOpened:detail="";property string version:"";property string runId:""
        title:"确认重跑失败任务？";message:"仅重跑所选工作流的失败任务及其依赖，可能产生CI费用；不会自动重试请求。";contextText:(root.remote.item.url||"")+"\n"+runId;primaryText:"重跑失败任务"
        onPrimaryRequested:if(root.remote.rerunWorkflow(version,runId))accept();else detail="工作流状态或版本已变化，请重新加载。"
    }
    Design.WorkbenchConfirmDialog {
        id:mergeConfirm;parent:Overlay.overlay;onOpened:detail=""
        property string version:"";property string head:"";property int method:1
        title:"确认合并PR？";message:"将合并已审阅的提交；平台分支保护仍然有效，失败不自动重试。";contextText:(root.remote.item.url||"")+"\n"+head;primaryText:"合并PR"
        onPrimaryRequested:if(root.remote.mergePull(version,method))accept();else detail="PR版本或状态已变化，请刷新后重新审阅。"
    }
    Component.onCompleted: if(remote.item.headSha)draft.bind(remote.item.url,remote.item.headSha,remote.item.baseSha)
    Connections { target: root.remote; function onChanged(){if(root.remote.item.headSha)draft.bind(root.remote.item.url,root.remote.item.headSha,root.remote.item.baseSha);if(root.selectedFile>=root.remote.rows.length)root.selectedFile=-1} function onMutationConfirmed(operation:int){if(operation===9)draft.markSubmitted()} }
    Text { Layout.fillWidth: true; text: (root.remote.item.headRef||"")+" → "+(root.remote.item.baseRef||"")+" · "+(root.remote.item.headSha||"").slice(0,12); color: Design.Theme.secondary; textFormat: Text.PlainText; elide: Text.ElideMiddle }
    Flow {
        Layout.fillWidth:true;spacing:6
        Design.DialogAction { text: Design.UiText.get("文件差异"); primary: root.remote.section===6; enabled: !root.remote.busy; onClicked: {root.selectedFile=-1;root.remote.loadSection(6)} }
        Design.DialogAction { text: Design.UiText.get("已有审查"); primary: root.remote.section===7; enabled: !root.remote.busy; onClicked: root.remote.loadSection(7) }
        Design.DialogAction { text: Design.UiText.get("运行检查"); primary: root.remote.section===8; enabled: !root.remote.busy; onClicked: root.remote.loadSection(8) }
        Design.DialogAction {text:Design.UiText.get("审查线程");enabled:!root.remote.busy;onClicked:{root.selectedFile=-1;root.remote.loadSection(14)}}
        Design.DialogAction {text:root.remote.rows[root.selectedFile]?.resolved?Design.UiText.get("恢复线程…"):Design.UiText.get("解决线程…");visible:root.remote.section===14;enabled:!root.remote.busy && !root.remote.uncertain && root.selectedFile>=0 && (root.remote.rows[root.selectedFile]?.resolved ? root.remote.rows[root.selectedFile]?.canUnresolve : root.remote.rows[root.selectedFile]?.canResolve);onClicked:{threadConfirm.version=root.remote.item.version;threadConfirm.threadId=root.remote.rows[root.selectedFile].id;threadConfirm.resolved=!root.remote.rows[root.selectedFile].resolved;threadConfirm.open()}}
        Design.DialogAction {text:Design.UiText.get("CI工作流");enabled:!root.remote.busy;onClicked:{root.selectedFile=-1;root.remote.loadSection(11)}}
        Design.DialogAction {text:Design.UiText.get("重跑失败任务…");visible:root.remote.section===11;enabled:!root.remote.busy && !root.remote.uncertain && root.selectedFile>=0 && !!root.remote.rows[root.selectedFile]?.canRerun;onClicked:{rerunConfirm.version=root.remote.item.version;rerunConfirm.runId=root.remote.rows[root.selectedFile].id;rerunConfirm.open()}}
        Design.DialogSelect {id:mergeMethod;Layout.preferredWidth:110;model:["Merge","Squash","Rebase"]}
        Design.DialogAction {text:Design.UiText.get("合并PR…");enabled:!root.remote.busy && !root.remote.uncertain && root.remote.item.state===1;onClicked:{mergeConfirm.version=root.remote.item.version;mergeConfirm.head=root.remote.item.headSha;mergeConfirm.method=mergeMethod.currentIndex+1;mergeConfirm.open()}}
        Design.DialogAction { text: Design.UiText.get("加载更多"); visible: !!root.remote.next; enabled: !root.remote.busy; onClicked: root.remote.loadSection(root.remote.section,true) }
    }
    SplitView {
        handle: Design.ConversationReadingArea.Divider {}
        Layout.fillWidth: true; Layout.fillHeight: true
        orientation: width<650?Qt.Vertical:Qt.Horizontal
        ListView {
            id: entries; SplitView.preferredWidth: 250; SplitView.preferredHeight: 180; SplitView.minimumWidth: 150; clip: true; reuseItems: true; spacing: 4; model: root.remote.rows
            ScrollBar.vertical: ScrollBar {width:6}
            delegate: ItemDelegate {
                id: entry; required property var modelData; required property int index
                width: entries.width; highlighted: root.selectedFile===index
                implicitHeight: Math.max(44,label.implicitHeight+18)
                contentItem: Text {id:label;text:entry.modelData.path || ((entry.modelData.author||entry.modelData.name||"")+" · "+(entry.modelData.statusLabel||""));textFormat:Text.PlainText;wrapMode:Text.Wrap;color:Design.Theme.text;font.pixelSize:Design.Theme.captionSize}
                onClicked: root.selectedFile=index
                background:Rectangle {radius: Design.Theme.controlRadius;color:entry.highlighted?Design.Theme.selected:entry.hovered?Design.Theme.hover:"transparent"}
            }
        }
        ColumnLayout {
            SplitView.minimumWidth: 200; SplitView.minimumHeight: 100; spacing: 8
            Loader {
                Layout.fillWidth: true; Layout.fillHeight: true
                sourceComponent: root.remote.section===6?patch:description
                Component { id:patch; ColumnLayout {
                    Text {Layout.fillWidth:true;text:root.file?root.file.path:Design.UiText.get("选择文件查看差异");color:Design.Theme.secondary;textFormat:Text.PlainText;elide:Text.ElideMiddle}
                    Design.CodeBlock {Layout.fillWidth:true;Layout.fillHeight:true;code:root.file?root.file.patch||Design.UiText.get("此文件没有可显示补丁，请在平台查看。"):"";language:"diff";controller:root.chat;filePath:root.file?root.file.path:"";maximumCodeHeight:Math.max(120,parent.height-70)}
                    Design.DialogAction {text:Design.UiText.get("添加行批注…");enabled:!!root.file && !root.file.truncated && draft.commentLines(root.file.patch||"").length>0 && !root.remote.busy;onClicked:{inlineComment.path=root.file.path;inlineComment.options=draft.commentLines(root.file.patch);inlineText.text="";lineChoice.currentIndex=0;inlineComment.open()}}
                } }
                Component { id:description; ScrollView {clip:true;TextArea {readonly property var row:root.remote.rows[root.selectedFile] || ({});text:(row.body||row.summary||row.statusLabel||"");readOnly:true;selectByMouse:true;textFormat:TextEdit.PlainText;wrapMode:TextEdit.Wrap;color:Design.Theme.text;background:Item{}}} }
            }
        }
    }
    Rectangle { Layout.fillWidth:true;implicitHeight:1;color:Design.Theme.border }
    Text { text:Design.UiText.get("审查草稿")+" · "+draft.headSha.slice(0,12)+" · "+draft.comments.length+Design.UiText.get(" 条行批注");color:Design.Theme.secondary;font.pixelSize:Design.Theme.captionSize }
    Design.DialogTextArea {id:reviewBody;objectName:"remoteReviewBody";Layout.fillWidth:true;Layout.preferredHeight:100;text:draft.body;onTextChanged:if(text!==draft.body)draft.body=text;placeholderText:Design.UiText.get("填写审查意见，草稿按PR提交版本保留")}
    RowLayout {
        Design.DialogSelect {id:eventChoice;Layout.fillWidth:true;model:[Design.UiText.get("评论"),Design.UiText.get("批准"),Design.UiText.get("请求修改")];currentIndex:draft.event-1;onActivated:draft.event=currentIndex+1}
        Design.DialogAction {text:Design.UiText.get("查看行批注");enabled:draft.comments.length>0;onClicked:commentsDialog.open()}
        Design.DialogAction {text:Design.UiText.get("提交审查…");primary:true;enabled:!!draft.headSha && draft.headSha===root.remote.item.headSha && draft.baseSha===root.remote.item.baseSha && !root.remote.busy && !root.remote.uncertain && !draft.error && !draft.submitted && reviewBody.text.length<=65536;onClicked:{submit.version=root.remote.item.version;submit.head=draft.headSha;submit.open()}}
    }
    Text {visible:!!text;Layout.fillWidth:true;text:root.translate(draft.error || root.notice);textFormat:Text.PlainText;wrapMode:Text.Wrap;color:Design.Theme.warning}
    Item {
        visible:false
        Design.WorkbenchDialog {
            id:inlineComment;property string path:"";property var options:[]
            parent:Overlay.overlay;anchors.centerIn:parent;modal:true;title:Design.UiText.get("添加行批注");sizeClass:Design.WorkbenchDialog.Wide;standardButtons:Dialog.NoButton
            contentItem:ColumnLayout {
                spacing:12
                Text {Layout.fillWidth:true;text:inlineComment.path;textFormat:Text.PlainText;wrapMode:Text.Wrap;color:Design.Theme.secondary}
                Design.DialogSelect {id:lineChoice;Layout.fillWidth:true;model:inlineComment.options.map(row=>row.label)}
                Design.DialogTextArea {id:inlineText;objectName:"remoteInlineComment";Layout.fillWidth:true;Layout.preferredHeight:140}
                Design.WorkbenchDialogActions {Layout.fillWidth:true;primaryText:"加入草稿";primaryEnabled:!!inlineText.text.trim() && inlineText.text.length<=1500;onCancelled:inlineComment.close();onPrimaryRequested:{const line=inlineComment.options[lineChoice.currentIndex];if(line && draft.addComment(inlineComment.path,line.line,line.side,inlineText.text))inlineComment.close()}}
            }
        }
        Design.WorkbenchDialog {
            id:commentsDialog;parent:Overlay.overlay;anchors.centerIn:parent;modal:true;title:Design.UiText.get("行批注草稿");sizeClass:Design.WorkbenchDialog.Wide;standardButtons:Dialog.Close
            contentItem:ListView {implicitHeight:Math.min(320,contentHeight);clip:true;model:draft.comments;spacing:12;delegate:ColumnLayout {id:commentRow;required property var modelData;required property int index;width:ListView.view.width
                Text {Layout.fillWidth:true;text:commentRow.modelData.path+":"+commentRow.modelData.line+" · "+commentRow.modelData.side+"\n"+commentRow.modelData.body;textFormat:Text.PlainText;wrapMode:Text.Wrap;color:Design.Theme.text}
                Design.DialogAction {text:Design.UiText.get("移除批注…");onClicked:{removeComment.index=commentRow.index;removeComment.open()}}
            }}
        }
        Design.WorkbenchConfirmDialog {id:removeComment;property int index:-1;title:Design.UiText.get("移除这条草稿批注？");message:Design.UiText.get("仅修改本地草稿，不影响已发布的审查。");primaryText:"移除";destructive:true;onPrimaryRequested:if(draft.removeComment(index))accept()}
        Design.WorkbenchConfirmDialog {
            id:submit;property string version:"";property string head:""
            title:Design.UiText.get("确认提交PR审查？");message:Design.UiText.get("此操作会发布到GitHub。提交前将重新核对PR版本，失败不会自动重试。");contextText:(root.remote.item.url||"")+"\n"+head;primaryText:"提交审查"
            onPrimaryRequested:{if(draft.headSha===head && root.remote.submitReview(version,draft.event,draft.body,draft.comments))accept();else{root.notice=Design.UiText.get("未能提交，请检查审查内容和版本；行批注需要先加载对应文件差异。");reject()}}
        }
    }
}
