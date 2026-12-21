pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
ColumnLayout {
    id:root
    required property var service
    required property string workspace
    property string jobId:""
    property int state:4
    property string detail:""
    property string hostDetail:""
    Design.SshRequestQueue {id:hostRequests;service:root.service}
    function hostAction(action){hostRequests.call("deployment-"+action,{workspace:root.workspace,deployment:deploymentId.text},v=>{if(v){const label=v.state===1?(v.ready===1?Design.UiText.get("宿主已就绪"):Design.UiText.get("宿主正在启动")):v.state===2?Design.UiText.get("宿主已停止"):v.state===3?Design.UiText.get("宿主异常退出"):v.state===4?Design.UiText.get("宿主状态待核对"):Design.UiText.get("请求已发送，请查询状态");root.hostDetail=label+(v.pid?" · PID "+v.pid:"")+(v.endpoint?"\n"+v.endpoint:"")+(v.detail?"\n"+v.detail:"")}})}
    readonly property bool busy:state===0
    Label {Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get("安装与当前系统及架构一致的EX可执行产物。依赖必须在远端可用；安装到新版本目录，不停止旧进程、不替换配对。首版不部署应用包或依赖库。");color:Design.Theme.secondary}
    Design.DialogInput {id:artifact;Layout.fillWidth:true;enabled:!root.busy;maximumLength:4096;placeholderText:Design.UiText.get("本机EX可执行文件绝对路径")}
    Design.DialogAction {text:Design.UiText.get("安装远程版本…");primary:true;enabled:!root.busy&&!!root.workspace&&!!artifact.text;onClicked:confirmation.open()}
    BusyIndicator {running:root.busy;visible:running;Layout.preferredWidth:24;Layout.preferredHeight:24}
    Label {Layout.fillWidth:true;wrapMode:Text.WrapAnywhere;text:root.detail;textFormat:Text.PlainText;color:root.state===3?Design.Theme.danger:Design.Theme.secondary}
    Design.DialogInput {id:deploymentId;Layout.fillWidth:true;placeholderText:Design.UiText.get("部署ID（可填写已安装版本以恢复管理）")}
    Flow {Layout.fillWidth:true;spacing:6
        Design.DialogAction {text:Design.UiText.get("启动独立宿主…");enabled:!!deploymentId.text&&hostRequests.pending.length===0;onClicked:startHost.open()}
        Design.DialogAction {text:Design.UiText.get("查询宿主");enabled:!!deploymentId.text&&hostRequests.pending.length===0;onClicked:root.hostAction("status")}
        Design.DialogAction {text:Design.UiText.get("停止此宿主…");enabled:!!deploymentId.text&&hostRequests.pending.length===0;onClicked:stopHost.open()}
    }
    Label {Layout.fillWidth:true;wrapMode:Text.WrapAnywhere;text:hostRequests.errorText||root.hostDetail;textFormat:Text.PlainText;color:hostRequests.errorText?Design.Theme.danger:Design.Theme.secondary}
    Item {Layout.fillHeight:true}
    Design.WorkbenchConfirmDialog {id:startHost;parent:Overlay.overlay;title:Design.UiText.get("启动独立远程宿主？");message:Design.UiText.get("使用此部署版本独立运行EX后台服务及数据目录，不修改其他版本、会话或配对。");contextText:deploymentId.text;onPrimaryRequested:{root.hostAction("start");accept()}}
    Design.WorkbenchConfirmDialog {id:stopHost;parent:Overlay.overlay;title:Design.UiText.get("停止此远程宿主？");message:Design.UiText.get("仅向此部署记录且身份已核对的宿主发送停止信号。资料保留，不自动重启。");contextText:deploymentId.text;destructive:true;onPrimaryRequested:{root.hostAction("stop");accept()}}

    Design.WorkbenchConfirmDialog {
        id:confirmation;parent:Overlay.overlay
        title:Design.UiText.get("安装并验证远程EX版本？")
        message:Design.UiText.get("会上传所选程序，并在远端执行 --remote-host-info 检查。只使用你信任的EX产物；不会启动后台服务或替换现有版本。")
        contextText:artifact.text;primaryText:Design.UiText.get("安装并验证")
        onPrimaryRequested:{
            const r=root.service.operate("deploy",{workspace:root.workspace,local:artifact.text})
            if(r.ok){root.jobId=r.result.id;root.state=0;root.detail=Design.UiText.get("正在预检远端…");accept()}
            else {root.detail=r.error;close()}
        }
    }
    Timer {interval:500;repeat:true;running:root.busy;onTriggered:{
        const r=root.service.operate("deployment",{id:root.jobId})
        if(!r.ok){root.state=3;root.detail=r.error;return}
        root.state=r.result.state
        if(root.state===2){deploymentId.text=root.jobId;root.detail=Design.UiText.get("远程版本已安装并通过协议检查")+"\n"+r.result.result.program}
        else if(root.state===3)root.detail=r.result.error
        else root.detail=r.result.phase===1?Design.UiText.get("正在预检远端…"):r.result.phase===2?Design.UiText.get("正在传输产物…"):Design.UiText.get("正在验证远程EX协议…")
    }}
}
