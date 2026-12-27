pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Design.WorkbenchDialog {
    id:root
    required property var controller
    property var task:({})
    property string requestId:""
    property string failure:""
    signal openedRequest()
    title:Design.UiText.get("发起人工参与")
    sizeClass:Design.WorkbenchDialog.Normal
    modal:true
    anchors.centerIn:Overlay.overlay
    onOpened:{requestId=controller.teamRuntime.newRequirementNoteRequestId();failure=""}
    contentItem:ColumnLayout {
        spacing:12
        Label {Layout.fillWidth:true;text:Design.UiText.get("未回复不代表已选择；其他工作继续。意见只关联当前请求。");wrapMode:Text.Wrap;color:Design.Theme.secondary;font.pixelSize:Design.Theme.bodySize}
        Design.DialogSelect {id:kind;Layout.fillWidth:true;model:[Design.UiText.get("补充信息"),Design.UiText.get("选择请求")];Accessible.name:Design.UiText.get("请求类型")}
        Design.DialogInput {id:subject;Layout.fillWidth:true;placeholderText:Design.UiText.get("事项标题");maximumLength:120;Accessible.name:placeholderText}
        Design.DialogTextArea {id:question;Layout.fillWidth:true;Layout.preferredHeight:100;placeholderText:Design.UiText.get("需要补充的信息或选择的问题");Accessible.name:placeholderText}
        Design.DialogTextArea {id:options;Layout.fillWidth:true;Layout.preferredHeight:100;visible:kind.currentIndex===1;placeholderText:Design.UiText.get("候选项，每行一项（2至6项）；仍可自由回复");Accessible.name:placeholderText}
        Label {Layout.fillWidth:true;visible:!!root.failure;text:Design.UiText.error(root.failure);color:Design.Theme.danger;wrapMode:Text.Wrap}
        Item {Layout.fillHeight:true}
    }
    footer:Design.WorkbenchDialogActions {
        primaryText:Design.UiText.get("创建并打开会话")
        onCancelled:root.close()
        onPrimaryRequested:{
            const runtime=root.controller.teamRuntime
            const id=runtime.createInformationRequest({id:root.requestId,task:root.task.id,source:root.task.participationSource,kind:kind.currentIndex+4,title:subject.text.trim(),question:question.text.trim(),options:kind.currentIndex===1?options.text.split("\n").map(s=>s.trim()).filter(s=>s):[]})
            if(!id){root.failure=runtime.error;return}
            const result=runtime.openParticipationNotice(id)
            if(result.error){root.failure=result.error;return}
            root.close();root.openedRequest()
        }
    }
}
