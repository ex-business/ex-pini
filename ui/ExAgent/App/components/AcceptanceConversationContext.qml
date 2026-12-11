pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 验收资料与人工意见共享聊天上下文；入口只补充草稿，不直接放行或派发返工。
ColumnLayout {
    id:root
    required property var controller
    required property var request
    property string failure:""
    readonly property bool canComment:request.kind===2 && [0,5].includes(request.state)
        && request.flowState!==4 && controller.projects.writable
        && controller.currentSessionId===request.session
    property string viewedRequest:""
    onRequestChanged:if(report.opened && (request.id!==viewedRequest || request.kind!==2))report.close()
    spacing:10
    Label {Layout.fillWidth:true;text:Design.UiText.get("整体验收");font.pixelSize:16;font.weight:Font.DemiBold;color:Design.Theme.text}
    Label {Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get(root.request.flowState===4?"验收已完成，报告与人工意见继续保留。":"在本会话查看验收报告并提出意见；明确返工范围后，由 AI 沿原任务继续处理。");color:Design.Theme.secondary}
    Design.DialogAction {Layout.fillWidth:true;text:Design.UiText.get("整体验收报告");contentItem:Label{text:parent.text;textFormat:Text.PlainText;color:parent.enabled?Design.Theme.text:Design.Theme.secondary;elide:Text.ElideRight;verticalAlignment:Text.AlignVCenter}
enabled:!!root.request.report;onClicked:{root.viewedRequest=root.request.id;report.open()}}
    Label {visible:!!root.request.deliveries?.length;text:Design.UiText.get("关联交付任务");color:Design.Theme.secondary;font.pixelSize:12}
    Repeater {
        model:root.request.deliveries || []
        delegate:RowLayout {
            required property var modelData
            Layout.fillWidth:true;spacing:8
            Design.Icon {name:"file";Layout.preferredWidth:16;Layout.preferredHeight:16;color:Design.Theme.secondary}
            Design.DialogAction {Layout.fillWidth:true;quiet:true;text:modelData.title;contentItem:Label{text:parent.text;textFormat:Text.PlainText;color:parent.enabled?Design.Theme.text:Design.Theme.secondary;elide:Text.ElideRight;verticalAlignment:Text.AlignVCenter}
onClicked:execution.show(modelData.workflow)}
            Design.DialogAction {
                quiet:true;text:Design.UiText.get("补充任务意见");enabled:root.canComment
                onClicked:{
                    // 重新经过宿主授权且核对请求身份；保留现有草稿，不发送任何消息。
                    const opened=root.controller.teamRuntime.openHumanParticipation(root.request.task)
                    root.failure=opened.error || ""
                    if(opened.request!==root.request.id || opened.session!==root.request.session)return
                    const reference=Design.UiText.get("请核对原任务")+"「"+modelData.title+"」（ID: "+modelData.id+"）：\n"
                    root.controller.draft+=(root.controller.draft.length?"\n\n":"")+reference
                }
            }
        }
    }
    Label {visible:!!root.failure;Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.error(root.failure);color:Design.Theme.warning}
    Design.TeamWorkflowDetails {id:execution;runtime:root.controller.teamRuntime}
    Design.WorkbenchDialog {
        id:report;title:Design.UiText.get("整体验收报告");sizeClass:Design.WorkbenchDialog.Tool;anchors.centerIn:Overlay.overlay
        contentItem:ScrollView {
            id:body;clip:true;contentWidth:availableWidth
            Design.ProjectTaskResult {width:body.availableWidth;controller:root.controller;identity:root.request.id || "";source:root.request.report || ""}
        }
        footer:Design.WorkbenchDialogActions {primaryText:Design.UiText.get("返回会话");onPrimaryRequested:report.close();onCancelled:report.close()}
    }
}
