pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Design.WorkbenchDialog {
    id:root
    required property var runtime
    property string runId:""
    property string tokenId:""
    property var contexts:[]
    property string failure:""
    signal conversationOpened(string session)
    title:Design.UiText.get("人工参与")
    sizeClass:Design.WorkbenchDialog.Compact
    anchors.centerIn:Overlay.overlay
    modal:true
    function show(run,token) {
        runId=run;tokenId=token;failure="";
        contexts=runtime.graphParticipationContexts(run,token);
        employee.currentIndex=contexts.length===1?0:-1;
        open();
    }
    contentItem:ColumnLayout {
        spacing:16
        Design.InterfaceLabel {Layout.fillWidth:true;text:Design.UiText.get("选择处理意见的员工，在会话中直接说明是否继续及修改建议。");wrapMode:Text.Wrap;color:Design.Theme.secondary;font.pixelSize:Design.Theme.bodySize}
        Design.DialogSelect {id:employee;Layout.fillWidth:true;model:root.contexts;textRole:"label";Accessible.name:Design.UiText.get("处理员工")}
        Design.InterfaceLabel {Layout.fillWidth:true;visible:!root.contexts.length;text:Design.UiText.get("当前没有可读取此节点成果的员工，请先检查团队授权。");wrapMode:Text.Wrap;color:Design.Theme.warning;font.pixelSize:Design.Theme.captionSize}
        Design.InterfaceLabel {Layout.fillWidth:true;visible:!!root.failure;text:Design.UiText.error(root.failure);wrapMode:Text.Wrap;color:Design.Theme.danger;font.pixelSize:Design.Theme.captionSize}
        Item {Layout.fillHeight:true}
    }
    footer:Design.WorkbenchDialogActions {
        primaryText:Design.UiText.get("打开会话")
        onPrimaryRequested: {
            const binding=root.contexts[employee.currentIndex]?.binding;
            if(!binding){root.failure="请选择处理员工。";return}
            const result=root.runtime.openGraphParticipation(root.runId,root.tokenId,binding);
            root.failure=result.error||"";
            if(result.session){root.close();root.conversationOpened(result.session)}
        }
        onCancelled:root.close()
    }
}
