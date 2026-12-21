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
    property string verification:""
    property bool expanded:false
    readonly property bool busy:state===0
    spacing:10
    Label {Layout.fillWidth:true;wrapMode:Text.Wrap;color:Design.Theme.secondary;text:Design.UiText.get("通过SFTP传输1GiB以内的普通文件，支持二进制；仅创建新目标，已有文件不会覆盖。两端暂存资料保留。")}
    Design.DialogSelect {id:direction;Layout.fillWidth:true;enabled:!root.busy;model:[Design.UiText.get("上传至远程工作区"),Design.UiText.get("下载到本机")]}
    Design.DialogInput {id:remoteFile;Layout.fillWidth:true;enabled:!root.busy;maximumLength:4096;placeholderText:Design.UiText.get("远程仓库内相对文件路径")}
    Design.DialogInput {id:localFile;Layout.fillWidth:true;enabled:!root.busy;maximumLength:4096;placeholderText:Design.UiText.get("本地文件绝对路径")}
    RowLayout {
        Design.DialogAction {text:Design.UiText.get("开始传输");primary:true;enabled:!root.busy&&!!root.workspace&&!!remoteFile.text&&!!localFile.text;onClicked:{
            const r=root.service.operate("transfer",{workspace:root.workspace,file:remoteFile.text,local:localFile.text,direction:direction.currentIndex+1})
            if(r.ok){root.jobId=r.result.id;root.state=0;root.verification="";root.expanded=false;root.detail=Design.UiText.get("正在创建快照并传输…")}
            else root.detail=r.error
        }}
        Design.DialogAction {text:Design.UiText.get("停止传输");visible:root.busy;onClicked:{const r=root.service.operate("transfer-cancel",{id:root.jobId});if(!r.ok)root.detail=r.error}}
        BusyIndicator {running:root.busy;visible:running;Layout.preferredWidth:24;Layout.preferredHeight:24}
    }
    Label {Layout.fillWidth:true;wrapMode:Text.Wrap;text:root.detail;textFormat:Text.PlainText;color:root.state===3?Design.Theme.danger:Design.Theme.secondary}
    Design.DialogAction {visible:!!root.verification;text:root.expanded?Design.UiText.get("收起校验详情"):Design.UiText.get("查看校验详情");onClicked:root.expanded=!root.expanded}
    Label {visible:root.expanded&&!!root.verification;Layout.fillWidth:true;wrapMode:Text.WrapAnywhere;text:root.verification;textFormat:Text.PlainText;color:Design.Theme.secondary}
    Item {Layout.fillHeight:true}
    Timer {interval:500;repeat:true;running:root.busy;onTriggered:{
        const r=root.service.operate("transfer-request",{id:root.jobId})
        if(!r.ok){root.state=3;root.detail=r.error;return}
        root.state=r.result.state
        if(root.state===2){const v=r.result.result;root.detail=Design.UiText.get("传输完成并通过SHA-256校验")+" · "+(v.size/1048576).toFixed(2)+" MiB";root.verification="SHA-256\n"+v.sha256+"\n"+v.cache}
        else if(root.state===3)root.detail=r.result.error
    }}
}
