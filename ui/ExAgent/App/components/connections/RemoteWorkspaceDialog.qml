pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
Design.WorkbenchDialog {
    id: root
    required property QtObject controller
    readonly property var sshService: controller.ssh
    // 插件尚未就绪时保持空态，不在页面初始化阶段解引用服务。
    readonly property var remoteBackend: sshService ? sshService.remote : null
    property string hostId: ""
    property string workspaceId: ""
    property string workspaceTitle: ""
    property string observedServer: ""
    property var pairs: []
    property int page: 0
    readonly property bool documentMatches: !!remoteBackend && !!remoteBackend.document && workspaceId!=="" && remoteBackend.documentWorkspace===workspaceId
    function fileTarget(){return {workspace:workspaceId,file:remoteBackend.documentFile}}
    title: Design.UiText.get("远程工作区")
    contentHeight: Math.min(650,maximumBodyHeight)
    anchors.centerIn:Overlay.overlay;modal:true;sizeClass:Design.WorkbenchDialog.Wide;standardButtons:Dialog.Close
    function refreshPairs(){const r=sshService.operate("pairs",{});if(r.ok)pairs=r.result.items}
    function begin(host,workspace,label){hostId=host;workspaceId=workspace;workspaceTitle=label||workspace;observedServer="";refreshPairs();open()}
    Design.SshRequestQueue {id:requests;service:root.controller.ssh}
    contentItem:ColumnLayout {
        implicitHeight:Math.min(650,root.maximumBodyHeight)
        Flow {
            Layout.fillWidth:true;spacing:6
            Design.DialogAction {text:Design.UiText.get("服务器配对");primary:root.page===0;onClicked:root.page=0}
            Design.DialogAction {text:Design.UiText.get("远程聊天");primary:root.page===1;onClicked:root.page=1}
            Design.DialogAction {text:Design.UiText.get("版本安装");primary:root.page===4;enabled:!!root.workspaceId;onClicked:root.page=4}
            Design.DialogAction {text:Design.UiText.get("文件传输");primary:root.page===3;enabled:!!root.workspaceId;onClicked:root.page=3}
            Design.DialogAction {text:Design.UiText.get("远程文件");primary:root.page===2;enabled:!!root.workspaceId;onClicked:root.page=2}
        }
        Design.SshDeploymentPane {visible:root.page===4;Layout.fillWidth:true;Layout.fillHeight:true;service:root.sshService;workspace:root.workspaceId}
        Design.SshTransferPane {visible:root.page===3;Layout.fillWidth:true;Layout.fillHeight:true;service:root.sshService;workspace:root.workspaceId}
        Label {visible:!!requests.errorText;text:requests.errorText;textFormat:Text.PlainText;wrapMode:Text.Wrap;Layout.fillWidth:true;color:Design.Theme.danger}
        ColumnLayout {
            visible:root.page===0;Layout.fillWidth:true;Layout.fillHeight:true
            Label {text:Design.UiText.get("使用已信任SSH主机连接运行中的EX服务；配对仅授权指定会话。");wrapMode:Text.Wrap;Layout.fillWidth:true;color:Design.Theme.secondary}
            Design.DialogInput {id:program;Layout.fillWidth:true;placeholderText:Design.UiText.get("远程 EX 可执行文件绝对路径");onTextChanged:root.observedServer=""}
            Design.DialogInput {id:endpoint;Layout.fillWidth:true;placeholderText:Design.UiText.get("远程 control.json 绝对路径");onTextChanged:root.observedServer=""}
            Design.DialogAction {text:Design.UiText.get("读取服务器身份");enabled:!!root.hostId;onClicked:requests.call("pair-probe",{host:root.hostId,program:program.text,endpoint:endpoint.text},r=>{if(r)root.observedServer=r.server})}
            Label {text:root.observedServer;textFormat:Text.PlainText;wrapMode:Text.Wrap;Layout.fillWidth:true}
            Design.DialogInput {id:session;Layout.fillWidth:true;placeholderText:Design.UiText.get("远程已配置的会话 ID")}
            Design.DialogInput {id:name;Layout.fillWidth:true;placeholderText:Design.UiText.get("配对名称")}
            Design.DialogAction {text:Design.UiText.get("确认身份并配对");primary:true;enabled:!!root.observedServer;onClicked:requests.call("pair-create",{host:root.hostId,program:program.text,endpoint:endpoint.text,expected:root.observedServer,session:session.text,name:name.text},r=>root.refreshPairs())}
            Item {Layout.fillHeight:true}
        }
        ColumnLayout {
            visible:root.page===1;Layout.fillWidth:true;Layout.fillHeight:true
            RowLayout {
                Design.DialogSelect {id:chosen;Layout.fillWidth:true;model:root.pairs.map(p=>p.name)}
                Design.DialogAction {text:Design.UiText.get("撤销配对");enabled:chosen.currentIndex>=0;onClicked:requests.call("pair-call",{pair:root.pairs[chosen.currentIndex].id,action:"revoke"},r=>{if(r)requests.errorText=Design.UiText.get("配对已撤销，远端记录保留。")})}
            }
            Design.RemoteAgentPanel {Layout.fillWidth:true;Layout.fillHeight:true;queue:requests;controller:root.controller;pairId:root.pairs[chosen.currentIndex]?.id||""}
        }
        ColumnLayout {
            visible:root.page===2;Layout.fillWidth:true;Layout.fillHeight:true
            RowLayout {
                Design.DialogInput {id:file;Layout.fillWidth:true;placeholderText:Design.UiText.get("仓库内相对文件路径")}
                Design.DialogAction {text:Design.UiText.get("读取远端");onClicked:requests.call("file-open",{workspace:root.workspaceId,file:file.text},r=>{})}
                Design.DialogAction {text:Design.UiText.get("保存草稿");enabled:root.documentMatches && root.remoteBackend.document.editable;onClicked:root.remoteBackend.document.save()}
                Design.DialogAction {text:Design.UiText.get("重试同步");enabled:root.documentMatches;onClicked:requests.call("file-sync",root.fileTarget(),r=>{})}
            }
            RowLayout {
                Design.DialogAction {text:Design.UiText.get("查看远端版本");enabled:root.documentMatches;onClicked:requests.call("file-compare",root.fileTarget(),r=>{})}
                Design.DialogAction {text:Design.UiText.get("已合并，按此版本同步");enabled:root.documentMatches&&!!root.remoteBackend.remoteVersion;onClicked:requests.call("file-rebase",Object.assign(root.fileTarget(),{version:root.remoteBackend.remoteVersion}),r=>{})}
            }
            ScrollView {visible:root.documentMatches&&!!root.remoteBackend.remoteVersion;Layout.fillWidth:true;Layout.preferredHeight:130
                TextArea {readOnly:true;selectByMouse:true;text:root.remoteBackend ? root.remoteBackend.remoteText : "";textFormat:TextEdit.PlainText;wrapMode:TextEdit.NoWrap;font.family:Design.Theme.monoFont;color:Design.Theme.text}
            }
            Label {visible:root.documentMatches;text:root.remoteBackend ? root.workspaceTitle+" / "+root.remoteBackend.documentFile : "";textFormat:Text.PlainText;wrapMode:Text.Wrap;Layout.fillWidth:true;color:Design.Theme.secondary}
            Label {text:root.documentMatches?root.remoteBackend.detail:Design.UiText.get("请选择此工作区的文件；其他工作区草稿已保留。");wrapMode:Text.Wrap;Layout.fillWidth:true;color:Design.Theme.secondary}
            Item {visible:!root.documentMatches;Layout.fillHeight:true}
            Loader {
                active:root.documentMatches;visible:active;Layout.fillWidth:true;Layout.fillHeight:true
                sourceComponent:Component {Design.WorkspaceEditor {showPreviewAction:false;showLanguageTools:false;document:root.remoteBackend.document;onDocumentAttached: textDocument=>root.remoteBackend.refreshEditorAccessibility(textDocument)}}
            }
        }
    }
}
