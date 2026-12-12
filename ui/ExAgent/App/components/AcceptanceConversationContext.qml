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
    signal commentPrepared()
    property bool useConversationNavigation: false
    signal conversationRequested(string workflow)
    readonly property bool canComment:request.kind===2 && [0,5].includes(request.state)
        && request.flowState!==4 && controller.projects.writable
        && controller.currentSessionId===request.session
    property string viewedRequest:""
    onRequestChanged:if(report.opened && (request.id!==viewedRequest || request.kind!==2))report.close()
    spacing:10
    Repeater {
        model:root.request.deliveries || []
        delegate:ColumnLayout {
            id:delivery
            required property var modelData
            Layout.fillWidth:true;spacing:8

            Design.ConversationRelatedItem {Layout.fillWidth:true;Layout.minimumWidth:0;text:delivery.modelData.title;caption:Design.UiText.get("本轮交付")
onClicked:{if(root.useConversationNavigation)root.conversationRequested(delivery.modelData.workflow);else execution.show(delivery.modelData.workflow)}}
            Design.DialogAction {
                visible:root.canComment;quiet:true;text:Design.UiText.get("补充任务意见");enabled:root.canComment
                onClicked:{
                    // 重新经过宿主授权且核对请求身份；保留现有草稿，不发送任何消息。
                    const opened=root.controller.teamRuntime.openHumanParticipation(root.request.task)
                    root.failure=opened.error || ""
                    if(opened.request!==root.request.id || opened.session!==root.request.session)return
                    const reference=Design.UiText.get("请核对原任务")+"「"+delivery.modelData.title+"」（ID: "+delivery.modelData.id+"）：\n"
                    root.controller.draft+=(root.controller.draft.length?"\n\n":"")+reference
                    root.commentPrepared()
                }
            }
        }
    }
    Design.ConversationRelatedItem {
        Layout.fillWidth:true
        text:Design.UiText.get("整体验收")
        caption:Design.UiText.get(root.request.flowState===4?"验收已完成":"当前会话")
        highlighted:true
    }
    Rectangle {Layout.fillWidth:true;implicitHeight:1;color:Design.Theme.border}
    Design.ConversationRelatedItem {
        Layout.fillWidth:true
        text:Design.UiText.get("整体验收报告")
        caption:Design.UiText.get("本轮验收资料")
        enabled:!!root.request.report
        onClicked:{root.viewedRequest=root.request.id;report.open()}
    }
    Label {visible:!!root.failure;Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.error(root.failure);color:Design.Theme.warning}
    Design.TeamWorkflowDetails {id:execution;runtime:root.controller.teamRuntime}
    Design.WorkbenchDialog {
        id:report;parent:Overlay.overlay;title:Design.UiText.get("整体验收报告");sizeClass:Design.WorkbenchDialog.Tool;anchors.centerIn:Overlay.overlay
        contentItem:ScrollView {
            id:body;clip:true;contentWidth:availableWidth
            Design.ProjectTaskResult {width:body.availableWidth;controller:root.controller;identity:root.request.id || "";source:root.request.report || ""}
        }
        footer:Design.WorkbenchDialogActions {primaryText:Design.UiText.get("返回会话");onPrimaryRequested:report.close();onCancelled:report.close()}
    }
}
