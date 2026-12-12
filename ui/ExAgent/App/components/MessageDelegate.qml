pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import ExAgent.Chat

Item {
    id: root
    property var delivery: ({})
    signal deliverableRequested(var entry)
    property string speakerName: ""
    property string speakerPosition: ""
    required property ChatController controller
    required property string messageId
    required property int rowIndex
    required property int messageKind
    required property string content
    required property string messageTitle
    required property int messageStatus
    required property bool expanded
    required property var contentBlocks
    required property var changedFiles
    required property var activity
    required property var activityGroup
    required property var attachments
    signal fileRequested(string path)
    signal imageRequested(var image)
    function openLink(link) {
        if (link.startsWith("file:")) fileRequested(link)
        else if (link.startsWith("https://") || link.startsWith("http://")) Qt.openUrlExternally(link)
    }
    property var outerWheel: null
    property bool pooled: false
    readonly property bool isUser: messageKind === MessageListModel.User
    readonly property bool isTool: messageKind === MessageListModel.Tool
    readonly property bool isNotice: messageKind === MessageListModel.Notice
    // 旧版媒体任务的辅助首帧仍保留在会话里，界面合并进序列预览，不重复占用聊天区域。
    readonly property bool auxiliaryMedia: isTool && Number(activity.sourceKind) === 2 && Number(activity.blockKind) === 5 && messageTitle === "首帧预览" && Boolean(activity.taskId)
    readonly property bool grouped: Number(activityGroup.count || 0) > 1
    readonly property bool groupHead: grouped && Number(activityGroup.first) === rowIndex
    readonly property bool groupCollapsed: grouped && Number(activityGroup.expansion) === 2
    readonly property bool groupHidden: groupCollapsed && !groupHead
    readonly property bool groupTransition: grouped && outerWheel && outerWheel.view.disclosureGroupId === String(activityGroup.id || "") && !outerWheel.animating
    visible: !auxiliaryMedia && implicitHeight > 0
    clip: groupTransition
    property bool headAnimating: false
    readonly property bool disclosureAnimating: rowDisclosure.running || headAnimating
    // 每行只保留一层高度补间，防止父层不断追赶子层高度而残留空白。
    Design.DisclosureHeight on implicitHeight { id: rowDisclosure; allowed: root.groupTransition && !root.groupHead && root.groupCollapsed }
    readonly property var bodyContent: body.item
    readonly property Item deliveryItem: isNotice ? fallback.item : bodyContent?.deliveryItem || null
    function messageContent(): Design.MessageContent {
        return root.isNotice ? body.item as Design.MessageContent : (root.bodyContent?.blockLayout as Design.MessageContent)
    }
    function readingBlock(view: Item): Item {
        const content = messageContent()
        return content ? content.readingBlock(view) : null
    }
    Design.MessageLayoutReservation {
        id: rowReservation
        policy: root.outerWheel && root.outerWheel.view ? root.outerWheel.view.renderPolicy : null
        // 工具展开状态由自己的布局动画处理，不用正文缓存覆盖动态块高度。
        key: root.isTool ? "" : "row:" + root.messageId + ":" + Design.Theme.font + ":" + Design.Theme.dark + (root.speakerName ? ":employee" : "") + (root.delivery.task ? ":deliverable" : "")
        contentWidth: root.width
        // 连续命令共享分组标题，行间只保留少量留白。
        naturalHeight: body.implicitHeight + (fallback.active ? fallback.implicitHeight + 8 : 0) + (root.isTool ? (root.messageTitle === "文件修改" ? 40 : root.grouped && !root.expanded && Number(root.activity.kind) === 2 ? 2 : 8) : root.isUser ? (root.speakerName ? 24 : 42) : root.isNotice ? 12 : 26)
        ready: Boolean(root.bodyContent) && root.bodyContent.layoutReady !== false
    }
    implicitHeight: auxiliaryMedia || groupHidden ? 0 : rowReservation.height

    // 每条消息只实例化自己的类型，不能用 visible=false 留下其他类型的全文布局。
    Loader {
        id: body
        active: !root.auxiliaryMedia && (!root.groupHidden || root.groupTransition)
        width: root.width
        sourceComponent: root.isUser ? userBody : root.isNotice ? noticeBody
                         : root.isTool ? (root.messageTitle === "文件修改" ? filesBody : toolBody) : assistantBody
    }
    component Deliverable: Loader {
        Layout.fillWidth: true
        active: !!root.delivery.task
        visible: active
        sourceComponent: Design.TaskDeliverablesCard {
            entry: root.delivery
            onClicked: root.deliverableRequested(root.delivery)
        }
    }
    // 旧回合没有助手正文时，成果附在执行通知下，不改通知正文的选择与定位。
    Deliverable {
        id: fallback
        width: root.width
        y: body.implicitHeight + 8
        active: root.isNotice && !!root.delivery.task
    }
    // 员工会话与任务回复复用同一身份行。
    component Speaker: Loader {
        Layout.fillWidth: true
        active: !!root.speakerName
        visible: active
        sourceComponent: Design.EmployeeIdentity {
            inlineRole: true
            user: root.isUser
            name: user ? Design.UiText.get("你") : root.speakerName
            position: user ? Design.UiText.get("用户") : root.speakerPosition
        }
    }
    Component {
        id: userBody
        ColumnLayout {
            readonly property bool layoutReady: userBubble.layoutReady
            spacing: 8
            Speaker {}
            Label { visible: !!root.activity["human-participation"]; text: Design.UiText.get("人工参与"); color: Design.Theme.accent; font.pixelSize: 12 }
            Design.UserMessageBubble { id: userBubble; flat: !!root.speakerName; pooled: root.pooled; renderPolicy: root.outerWheel && root.outerWheel.view ? root.outerWheel.view.renderPolicy : null; Layout.fillWidth: true; text: root.content; messageId: root.messageId; selectionManager: root.outerWheel ? root.outerWheel.selectionManager : null; selectionView: root.outerWheel ? root.outerWheel.view : null; onLinkActivated: (link) => root.openLink(link) }
            Design.MessageAttachments { visible: root.attachments.length > 0; Layout.fillWidth: true; attachments: root.attachments; onImageRequested: (image) => root.imageRequested(image) }
        }
    }

    Component {
        id: noticeBody
        Design.MessageContent { runningNotice: root.messageStatus === 1 && root.activity.serviceId === "codex-agent" && !root.controller.agent.stopping && !root.controller.agent.approval.token; pooled: root.pooled; blocks: root.contentBlocks; messageId: root.messageId; controller: root.controller; outerWheel: root.outerWheel; onLinkActivated: (link) => root.openLink(link) }
    }

    Component {
        id: filesBody
        Design.ChangedFilesCard { files: root.changedFiles; messageId: root.messageId; selectionManager: root.outerWheel ? root.outerWheel.selectionManager : null; outerWheel: root.outerWheel; onFileRequested: (path) => root.fileRequested(path) }
    }
    Component {
        id: toolBody
        ColumnLayout {
            spacing: 3
            Design.ActivityGroupHeader {
                Layout.fillWidth: true
                visible: root.groupHead
                group: root.activityGroup; messageId: root.messageId
                selectionManager: root.outerWheel ? root.outerWheel.selectionManager : null
                onToggleRequested: {
                    if (root.outerWheel && root.outerWheel.view) root.outerWheel.view.pinMessageAnchor(root.messageId, root.mapToItem(root.outerWheel.view, 0, 0).y)
                    if (root.outerWheel && root.outerWheel.selectionManager) root.outerWheel.selectionManager.layoutChangeStarting()
                    if (root.outerWheel && root.outerWheel.view) root.outerWheel.view.beginGroupDisclosure(String(root.activityGroup.id || ""))
                    root.controller.messages.toggleActivityGroup(root.rowIndex)
                    if (root.outerWheel && root.outerWheel.selectionManager) Qt.callLater(root.outerWheel.selectionManager.layoutChangeFinished)
                    if (root.outerWheel && root.outerWheel.view) root.outerWheel.view.settlePinnedMessage()
                }
            }
            Item {
                id: toolViewport
                Layout.fillWidth: true
                // 非组头保留正文自然高度，由整行唯一的动画视口裁切，避免先清空再收缩。
                implicitHeight: root.groupCollapsed && root.groupHead ? 0 : toolRow.implicitHeight
                clip: true
                visible: !root.groupCollapsed || root.groupTransition
                Design.DisclosureHeight on implicitHeight { allowed: root.groupTransition && root.groupHead && root.groupCollapsed; onRunningChanged: root.headAnimating = running }
                Design.DisclosureEntrance {
                    surface: toolViewport
                    contentKey: root.messageId
                    expanded: !root.groupCollapsed
                    allowed: !(root.outerWheel && root.outerWheel.animating)
                }
                Rectangle { visible: root.grouped; x: 6; width: 1; height: parent.height; color: Design.Theme.border }
                Design.ToolActivityRow {
                    id: toolRow
                    x: root.grouped ? 22 : 0; width: parent.width - x
                    messageId: root.messageId
                    blockOffset: root.groupHead ? 1 : 0
                    activity: root.activity; attachments: root.attachments; title: root.messageTitle
                    details: root.content; status: root.messageStatus; expanded: root.expanded
                    controller: root.controller; outerWheel: root.outerWheel
                    onToggleRequested: { if (root.outerWheel) root.outerWheel.view.beginContentDisclosure(); root.controller.messages.toggleExpanded(root.rowIndex) }
                    onImageRequested: (image) => root.imageRequested(image)
                }
            }
        }
    }

    Component {
        id: assistantBody
        ColumnLayout {
            readonly property alias blockLayout: assistantContent
            readonly property bool layoutReady: assistantContent.layoutReady
            spacing: root.speakerName ? 8 : 14
            Speaker {}
            Design.MessageContent { pooled: root.pooled; id: assistantContent; Layout.fillWidth: true; blocks: root.contentBlocks; suppressedLanguages: proposalCard.item?.formatted?["pini-config","pini-trigger"]:[]; messageId: root.messageId; controller: root.controller; outerWheel: root.outerWheel; onLinkActivated: (link) => root.openLink(link) }
            Loader {
                id:proposalCard
                Layout.fillWidth:true
                active:root.messageStatus===0 && (root.content.includes("```pini-config") || root.content.includes("```pini-trigger")) && !!root.controller.teamRuntime
                visible:active && !!item?.hasProposal
                sourceComponent:Design.ConfigurationProposalCard {controller:root.controller;messageId:root.messageId}
            }
            Design.MessageAttachments { visible: root.attachments.length > 0; Layout.fillWidth: true; attachments: root.attachments; onImageRequested: (image) => root.imageRequested(image) }
            readonly property alias deliveryItem: deliveryLoader.item
            Deliverable { id: deliveryLoader }
            Design.MessageActions {
                visible: root.messageStatus !== 1
                pooled: root.pooled
                text: root.content
                onCopyRequested: (text) => root.controller.copyText(text)
            }
        }
    }
}
