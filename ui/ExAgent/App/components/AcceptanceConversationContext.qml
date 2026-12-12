pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "AcceptancePresentation.js" as Presentation

// 验收资料与人工意见共享聊天上下文；入口只补充草稿，不直接放行或派发返工。
ColumnLayout {
    id:root
    required property var controller
    required property var request
    property string failure:""
    signal commentPrepared()
    property bool useConversationNavigation: false
    signal conversationRequested(string workflow)
    readonly property bool canComment: Presentation.canComment(request)
        && !controller.previewMode && controller.projects.writable
        && controller.currentSessionId===request.session
    spacing:10
    Repeater {
        model:root.request.deliveries || []
        delegate:ColumnLayout {
            id:delivery
            required property var modelData
            Layout.fillWidth:true;spacing:8

            Design.ConversationRelatedItem {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: delivery.modelData.title
                caption: Presentation.delivery(delivery.modelData, key => Design.UiText.get(key))
                onClicked: {
                    if (root.useConversationNavigation) root.conversationRequested(delivery.modelData.workflow)
                    else execution.show(delivery.modelData.workflow)
                }
            }
            Design.DialogAction {
                visible: root.canComment && !!delivery.modelData.id
                enabled: visible
                quiet: true
                text: Design.UiText.get("补充任务意见")
                Accessible.name: text + " · " + delivery.modelData.title
                onClicked:{
                    root.prepareComment(delivery.modelData)
                }
            }
        }
    }
    Design.ConversationRelatedItem {
        Layout.fillWidth:true
        text:Design.UiText.get("整体验收")
        caption: [Presentation.status(root.request, key => Design.UiText.get(key)), root.request.employee].filter(Boolean).join(" · ")
        emphasized: root.canComment
        highlighted:true
    }
    Rectangle {Layout.fillWidth:true;implicitHeight:1;color:Design.Theme.border}
    Design.ConversationRelatedItem {
        Layout.fillWidth:true
        // 旧消息尚未加载时列表头用于分页，保留侧栏报告入口。
        visible: !root.useConversationNavigation || root.controller.messages.hasOlder
        text:Design.UiText.get("整体验收报告")
        caption:Design.UiText.get("本轮验收资料")
        enabled:!!root.request.report
        onClicked: report.show(false)
    }
    Label {
        visible: root.useConversationNavigation && !root.controller.messages.hasOlder
        Layout.fillWidth: true
        text: Design.UiText.get("文档与成果在消息中查看")
        color: Design.Theme.secondary
        font.pixelSize: 12
        wrapMode: Text.Wrap
    }
    function prepareComment(item) {
        // 授权刷新可能重建任务行。先保存所点任务的身份，返回时再次核对原请求和会话。
        if (!canComment || !item.id) return
        const before = request.id
        const reference = Design.UiText.get("请核对原任务") + "「" + item.title + "」（ID: " + item.id + "）：\n"
        const opened = controller.teamRuntime.openHumanParticipation(request.task)
        failure = opened.error || ""
        if (!canComment || opened.request !== before || request.id !== before || opened.session !== request.session) return
        controller.draft += (controller.draft.length ? "\n\n" : "") + reference
        commentPrepared()
    }
    Label {visible:!!root.failure;Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.error(root.failure);color:Design.Theme.warning}
    Design.TeamWorkflowDetails {id:execution;runtime:root.controller.teamRuntime}
    Design.AcceptanceReadingDialog { id: report; controller: root.controller; request: root.request }
}
