pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
Design.WorkbenchDialog {
    id: panel
    required property QtObject chat
    property int page: 0
    property string selectedUrl: ""
    property string notice: ""
    readonly property var workspaces: visible?chat.projects.rows.filter(row=>row.kind===ProjectNavigator.WorkspaceRow):[]
    function message(value) {
        const source=String(value||"")
        const http=source.match(/^远端请求失败（HTTP (\d+)），未自动重试。$/)
        if(http)return Design.UiText.get("远端请求失败（HTTP %1），未自动重试。").replace("%1",http[1])
        const prefix="审查已提交："
        return source.startsWith(prefix)?Design.UiText.get(prefix)+source.slice(prefix.length):Design.UiText.get(source)
    }
    function present(url="") {notice="";open();workspace.currentIndex=panel.workspaces.findIndex(ws=>ws.workspace===panel.chat.currentWorkspaceId);if(url){selectedUrl=url;taskDetail.inspect(url);page=1}else page=0}
    parent:Overlay.overlay;anchors.centerIn:parent;modal:true;sizeClass:Design.WorkbenchDialog.Tool;title:Design.UiText.get("任务与PR")
    closePolicy: taskDetail.writing?Popup.NoAutoClose:Popup.CloseOnEscape
    onClosed:{catalog.cancel();taskDetail.cancel()}
    TaskRemote {id:catalog}
    TaskRemote {id:taskDetail}
    TaskStatus {id:links}
    contentItem:ColumnLayout {
        spacing:12
        Layout.preferredHeight:Math.min(720,panel.maximumBodyHeight)
        RowLayout {
            Layout.fillWidth:true
            Design.DialogAction {text:Design.UiText.get("发现工单");primary:panel.page===0;enabled:!taskDetail.writing;onClicked:panel.page=0}
            Design.DialogAction {text:Design.UiText.get("工单详情");primary:panel.page===1;enabled:!!taskDetail.item.url && !taskDetail.writing;onClicked:panel.page=1}
            Design.DialogAction {text:Design.UiText.get("PR审查");primary:panel.page===2;visible:taskDetail.item.kind===1;enabled:!taskDetail.writing;onClicked:{panel.page=2;taskDetail.loadSection(6)}}
            Item {Layout.fillWidth:true}
            Design.DialogAction {text:Design.UiText.get("刷新");enabled:!taskDetail.busy && panel.page!==0;onClicked:taskDetail.refresh()}
            Design.DialogAction {text:Design.UiText.get("在平台打开");enabled:!!panel.selectedUrl;onClicked:links.openSource(panel.selectedUrl)}
        }
        ColumnLayout {
            visible:panel.page===0;Layout.fillWidth:true;Layout.fillHeight:true
            RowLayout {
                Layout.fillWidth:true
                Design.DialogSelect {id:provider;model:["GitHub","Linear","Jira"];enabled:!catalog.busy}
                Design.DialogInput {id:scope;objectName:"remoteTaskScope";Layout.fillWidth:true;placeholderText:Design.UiText.get("GitHub仓库、Linear组织或Jira站点HTTPS地址")}
                Design.DialogAction {id:pulls;checkable:true;checked:false;visible:provider.currentIndex===0;text:checked?"PR":"Issue"}
            }
            RowLayout {
                Layout.fillWidth:true
                Design.DialogInput {id:query;objectName:"remoteTaskQuery";Layout.fillWidth:true;maximumLength:512;placeholderText:Design.UiText.get("搜索工单标题或描述");onAccepted:search.clicked()}
                Design.DialogAction {id:search;text:Design.UiText.get("搜索");primary:true;enabled:!catalog.busy && !!scope.text.trim();onClicked:catalog.discover(provider.currentIndex+2,scope.text,query.text,pulls.checked,false)}
            }
            ListView {
                id:results;Layout.fillWidth:true;Layout.fillHeight:true;Layout.preferredHeight:420;clip:true;reuseItems:true;spacing:6;model:catalog.rows
                ScrollBar.vertical:ScrollBar {width:6}
                delegate:ItemDelegate {
                    id:row;required property var modelData;width:results.width;implicitHeight:Math.max(62,label.implicitHeight+18)
                    contentItem:Column {
                        Text {id:label;width:parent.width;text:row.modelData.title;textFormat:Text.PlainText;wrapMode:Text.Wrap;color:Design.Theme.text;font.pixelSize:Design.Theme.bodySize}
                        Text {width:parent.width;text:row.modelData.label+" · "+row.modelData.statusLabel;textFormat:Text.PlainText;elide:Text.ElideMiddle;color:Design.Theme.secondary;font.pixelSize:Design.Theme.compactSize}
                    }
                    onClicked:{panel.selectedUrl=modelData.url;taskDetail.inspect(modelData.url);panel.page=1}
                    background:Rectangle {radius: Design.Theme.messageRadius;color:row.hovered?Design.Theme.hover:Design.Theme.surface}
                }
            }
            Design.DialogAction {text:Design.UiText.get("加载更多");visible:!!catalog.next;enabled:!catalog.busy;onClicked:catalog.discover(provider.currentIndex+2,scope.text,query.text,pulls.checked,true)}
        }
        Loader {
            Layout.fillWidth:true;Layout.fillHeight:true;Layout.preferredHeight:520;visible:panel.page!==0;active:visible
            sourceComponent:panel.page===2?review:issue
            Component {id:issue;Design.TaskIssueEditor {remote:taskDetail;translate:value=>panel.message(value)}}
            Component {id:review;Design.TaskPullReviewPane {remote:taskDetail;chat:panel.chat;translate:value=>panel.message(value)}}
        }
        RowLayout {
            visible:panel.page!==0 && !!taskDetail.item.url;Layout.fillWidth:true
            Text {text:Design.UiText.get("关联到工作区");color:Design.Theme.secondary}
            Design.DialogSelect {id:workspace;Layout.fillWidth:true;model:panel.workspaces.map(ws=>ws.projectTitle+" / "+ws.title);Component.onCompleted:currentIndex=panel.workspaces.findIndex(ws=>ws.workspace===panel.chat.currentWorkspaceId)}
            Design.DialogAction {text:Design.UiText.get("关联");enabled:workspace.currentIndex>=0 && panel.chat.projects.writable;onClicked:{const ws=panel.workspaces[workspace.currentIndex];panel.notice=ws && panel.chat.linkWorkspaceTask(ws.project,ws.workspace,panel.selectedUrl)?Design.UiText.get("已关联工作区"):panel.chat.errorMessage}}
        }
        Design.SelectableText {
            id:progress;Layout.fillWidth:true;visible:panel.page===0?catalog.busy:taskDetail.busy
            text:Design.UiText.get(panel.page===0 || taskDetail.state===1?"正在读取任务…":taskDetail.state===2?"正在核对远端版本…":taskDetail.state===3?"正在写入远端…":"正在读回确认…")
            textFormat:TextEdit.PlainText;color:Design.Theme.secondary;font.pixelSize:Design.Theme.captionSize
            Design.ExecutionIndicator {anchors.fill:parent;label:progress;running:progress.visible}
        }
        Text {visible:!!text;Layout.fillWidth:true;text:panel.message(panel.page===0?(catalog.error||catalog.notice):taskDetail.error||taskDetail.notice||panel.notice);color:Design.Theme.warning;textFormat:Text.PlainText;wrapMode:Text.Wrap}
        Design.DialogAction {visible:taskDetail.uncertain;text:Design.UiText.get("已在平台核对未决结果…");onClicked:acknowledge.open()}
    }
    footer:Design.WorkbenchDialogActions {primaryText:"关闭";primaryEnabled:!taskDetail.writing;onPrimaryRequested:panel.close();onCancelled:if(!taskDetail.writing)panel.close()}
    Item {visible:false;Design.WorkbenchConfirmDialog {id:acknowledge;title:Design.UiText.get("确认已经人工核对？");message:Design.UiText.get("这不会重新发送请求。请确认已在平台查看上次操作结果，再解除写入保护。");primaryText:"已核对";onPrimaryRequested:{taskDetail.acknowledgeUncertain();accept()}}}
}
