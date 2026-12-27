pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ExAgent.App as Design
import ExAgent.Chat
import "WallpaperIntent.js" as WallpaperIntent

Item {
    id: root
    property var delivery: ({})
    readonly property bool dispatched: isUser && !!activity.dispatchRun
    property var dispatchDetails: ({})
    signal instructionRequested()
    signal deliverableRequested(var entry)
    property string speakerName: ""
    property string speakerPosition: ""
    required property QtObject controller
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
    // 宽栏正文与姓名对齐，窄栏优先留给代码和长文本。沿用用户设定的聊天栏宽。
    readonly property int gutter: speakerName && width >= 510 ? 36 : 0
    readonly property bool isUser: messageKind === MessageListModel.User
    // 只弱化成功的短服务事件，失败、审批和包含文档的通知仍由原渲染器完整展示。
    readonly property bool completion: isNotice && messageStatus === 0 && activity.serviceId === "codex-agent"
        && activity.taskState === 2 && contentBlocks.length === 1 && !messageTitle
        && content.length <= 96 && !/[\r\n`*_#<>\[\]]/.test(content)
    // 仅隐藏成功回执的正文，旧回合挂在通知上的成果仍保留独立入口。
    readonly property bool foldedReceipt: isNotice && activity.foldedReceipt === true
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
    clip: groupTransition || rowDisclosure.running
    property bool headAnimating: false
    readonly property bool disclosureAnimating: rowDisclosure.running || headAnimating
    // 每行只保留一层高度补间，防止父层不断追赶子层高度而残留空白。
    Design.DisclosureHeight on implicitHeight { id: rowDisclosure
        manual: !root.grouped
        allowed: root.grouped ? root.groupTransition && !root.groupHead && root.groupCollapsed
                              : !root.pooled && !(root.outerWheel && root.outerWheel.animating) }
    readonly property var bodyContent: body.item
    readonly property Item deliveryItem: isNotice ? fallback.item : bodyContent?.deliveryItem || null
    function messageContent(): Design.MessageContent {
        return root.completion ? null : root.isNotice ? body.item as Design.MessageContent : (root.bodyContent?.blockLayout as Design.MessageContent)
    }
    function readingBlock(view: Item): Item {
        const content = messageContent()
        return content ? content.readingBlock(view) : null
    }
    Design.MessageLayoutReservation {
        id: rowReservation
        policy: root.outerWheel && root.outerWheel.view ? root.outerWheel.view.renderPolicy : null
        // 工具展开状态由自己的布局动画处理，不用正文缓存覆盖动态块高度。
        key: root.isTool || root.dispatched || !!root.delivery.summary ? "" : "row:" + root.messageId + ":" + Design.Theme.font + ":" + Design.Theme.dark + (root.speakerName ? ":employee" : "") + (root.delivery.task ? ":deliverable" : "")
        contentWidth: root.width
        // 连续工具记录采用紧凑间距；消息间的呼吸空间不随正文流式更新变化。
        readonly property int gap: root.isTool
            ? (root.messageTitle === "文件修改" ? 24 : root.grouped && !root.expanded ? 3 : 8)
            : root.dispatched || root.isNotice ? 12 : root.isUser ? 22 : 20
        naturalHeight: body.implicitHeight + (fallback.active ? fallback.implicitHeight + 8 : 0) + gap
        ready: Boolean(root.bodyContent) && root.bodyContent.layoutReady !== false
    }
    implicitHeight: auxiliaryMedia || groupHidden ? 0
                    : foldedReceipt ? (fallback.active ? fallback.implicitHeight + 12 : 0) : rowReservation.height

    // 每条消息只实例化自己的类型，不能用 visible=false 留下其他类型的全文布局。
    Loader {
        id: body
        active: !root.foldedReceipt && !root.auxiliaryMedia && (!root.groupHidden || root.groupTransition)
        width: root.width
        sourceComponent: root.isUser ? userBody : root.completion ? completionBody : root.isNotice ? noticeBody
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
        y: root.foldedReceipt ? 0 : body.implicitHeight + 8
        active: root.isNotice && !!root.delivery.task
    }
    Component {
        id: userBody
        ColumnLayout {
            readonly property bool layoutReady: !userText.active || !!textArea.bubble?.layoutReady
            spacing: 8
            // 普通提问右对齐，派发原文仍在指令折叠区。人工参与标识始终独立保留。
            Design.InterfaceLabel { Layout.alignment: Qt.AlignRight; visible: !!root.activity["human-participation"]; text: Design.UiText.get("人工参与"); color: Design.Theme.accent; font.pixelSize: Design.Theme.captionSize }
            Design.DispatchDisclosure {
                Layout.fillWidth: true
                visible: root.dispatched
                expanded: !!root.activity.instructionOpen
                employee: root.dispatchDetails.employee || ""
                taskTitle: root.dispatchDetails.dispatchTitle || root.dispatchDetails.label || root.dispatchDetails.title || ""
                enabled: root.dispatchDetails.session === root.controller.currentSessionId && root.dispatchDetails.run === root.activity.dispatchRun
                onClicked: {
                    const view = root.outerWheel?.view
                    // 用户在阅读指令时保留标题位置，不用整行 Contain 把长正文滚进视口。
                    if (view) view.beginContentDisclosure()
                    const wasOpen = expanded
                    textArea.openedBy = wasOpen ? "" : root.messageId
                    const headerY = view ? root.mapToItem(view, 0, 0).y : 0
                    root.instructionRequested()
                    if (view && expanded !== wasOpen)
                        view.holdInstructionHeader(root.messageId, headerY, expanded)
                }
            }
            Item {
                id: textArea
                Layout.fillWidth: true
                // 保持测量宽度独立于展开高度。富文本准备完成前不发布估算高度，也不二次淡入。
                property string openedBy: ""
                readonly property Design.UserMessageBubble bubble: userText.item as Design.UserMessageBubble
                readonly property bool measured: userText.active && !!bubble && (bubble.hasPresentation || bubble.layoutReady)
                Connections {
                    target: root
                    function onPooledChanged() { if (root.pooled) textArea.openedBy = "" }
                    function onMessageIdChanged() { textArea.openedBy = "" }
                }
                visible: root.dispatched ? implicitHeight > 0 : userText.active
                implicitHeight: root.dispatched && !measured ? 0 : userText.implicitHeight
                clip: reveal.running
                Design.DisclosureHeight on implicitHeight {
                    id: reveal
                    revealOnly: true
                    allowed: root.dispatched && textArea.openedBy === root.messageId && !root.pooled
                             && !(root.outerWheel && root.outerWheel.animating)
                }
                Loader {
                    id: userText
                    // 折叠时父项尚未参与布局，直接用消息列宽，避免先按零宽排版。
                    width: root.width
                    active: !root.dispatched || (!!root.activity.instructionOpen && root.dispatchDetails.session === root.controller.currentSessionId)
                    sourceComponent: Design.UserMessageBubble {
                        flat: root.dispatched
                        instruction: root.dispatched
                        pooled: root.pooled
                        renderPolicy: root.outerWheel?.view?.renderPolicy ?? null
                        text: root.content
                        messageId: root.messageId
                        selectionManager: root.outerWheel?.selectionManager ?? null
                        selectionView: root.outerWheel?.view ?? null
                        onLinkActivated: link => root.openLink(link)
                    }
                }
            }
            Design.MessageAttachments {
                visible: root.attachments.length > 0
                attachments: root.attachments
                // 消息图片跟随提问靠右收拢，页面选区和文件沿用各自的阅读布局。
                questionImages: !root.dispatched && root.attachments.length > 0 &&
                                root.attachments.every(a => a.kind === 1 && !!a.url)
                Layout.fillWidth: true
                Layout.maximumWidth: questionImages ? Math.min(root.width * 0.85, stripWidth) : Infinity
                Layout.alignment: Qt.AlignRight
                onImageRequested: (image) => root.imageRequested(image)
            }
        }
    }

    Component {
        id: completionBody
        Design.SelectableText {
            text: root.content
            textFormat: TextEdit.PlainText
            wrapMode: TextEdit.Wrap
            color: Design.Theme.secondary
            font.pixelSize: Design.Theme.captionSize
            messageId: root.messageId
            selectionManager: root.outerWheel?.selectionManager ?? null
            selectionView: root.outerWheel?.view ?? null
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
            spacing: 4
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
                Rectangle { visible: root.grouped; x: 16; width: 1; height: parent.height; color: Design.Theme.border }
                Design.ToolActivityRow {
                    id: toolRow
                    x: root.grouped ? 30 : 0; width: Math.max(0, parent.width - x)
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
            id: assistantLayout
            readonly property alias blockLayout: assistantContent
            readonly property bool layoutReady: assistantContent.layoutReady
            spacing: 10
            RowLayout {
                Layout.fillWidth: true
                visible: !!root.speakerName
                spacing: 8
                Design.DefaultAvatar {
                    identity: root.speakerName
                    Layout.preferredWidth: 28; Layout.preferredHeight: 28
                }
                Design.InterfaceLabel {
                    text: root.speakerName
                    textFormat: Text.PlainText
                    font.pixelSize: Design.Theme.bodySize; font.weight: Font.Bold; color: Design.Theme.text
                    Layout.maximumWidth: Math.max(40, root.width * 0.5)
                    elide: Text.ElideRight
                }
                Design.InterfaceLabel {
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    text: root.speakerPosition && root.speakerPosition !== root.speakerName ? root.speakerPosition : "AI"
                    textFormat: Text.PlainText
                    font.pixelSize: Design.Theme.bodySize; color: Design.Theme.secondary; elide: Text.ElideRight
                }
            }
            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: root.gutter
                visible: !!root.delivery.summary
                spacing: 8
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    // 只展示员工建议，不能把验收建议当作用户已经确认。
                    text: Design.UiText.get(root.delivery.decision === 1 ? "建议通过" : "建议返工")
                          + (root.delivery.score !== undefined ? " · " + root.delivery.score + "/100" : "")
                    color: root.delivery.decision === 1 ? Design.Theme.secondary : Design.Theme.warning
                    font.pixelSize: Design.Theme.captionSize
                }
                Design.DialogAction {
                    quiet: true
                    text: Design.UiText.get(root.expanded ? "收起原文" : "查看原文")
                    onClicked: {
                        const view = root.outerWheel?.view
                        rowDisclosure.arm()
                        if (view) view.pinMessageAnchor(root.messageId, root.mapToItem(view, 0, 0).y)
                        root.controller.messages.toggleExpanded(root.rowIndex)
                        if (view) view.settlePinnedMessage()
                    }
                }
            }
            // 流式生成期间保留自然语言说明，协议块完成后由预览卡接管。中断时仍可读原文。
            readonly property bool preparingPlan: root.messageStatus === 1 && !!root.speakerName &&
                (root.content.includes("```pini-config") || root.content.includes("```pini-trigger"))
            Design.InterfaceLabel {
                visible: assistantLayout.preparingPlan
                text: Design.UiText.get("正在整理配置方案…")
                color: Design.Theme.secondary
                font.pixelSize: Design.Theme.bodySize
            }
            // 只解析已完成的独立外观块，流式片段、未知字段和普通代码保持原文。
            readonly property var wallpaperPlan: root.messageStatus === 0 && !root.controller.previewMode
                && root.content.includes("```pini-appearance") ? WallpaperIntent.extract(root.content) : null
            Design.MessageContent { pooled: root.pooled; id: assistantContent; Layout.leftMargin: root.gutter; Layout.fillWidth: true; blocks: root.contentBlocks; suppressedLanguages: actionCard.item?.supported ? ["pini-open"] : assistantLayout.wallpaperPlan ? ["pini-appearance"] : (assistantLayout.preparingPlan || proposalCard.item?.formatted) ?["pini-config","pini-trigger"]:[]; messageId: root.messageId; controller: root.controller; outerWheel: root.outerWheel; onLinkActivated: (link) => root.openLink(link) }
            Loader {
                Layout.fillWidth: true
                active: !root.pooled && !!assistantLayout.wallpaperPlan
                visible: active
                sourceComponent: Design.WallpaperProposal {
                    plan: assistantLayout.wallpaperPlan
                    identity: root.controller.currentSessionId + "/" + root.messageId
                }
            }
            Loader {
                id: actionCard
                Layout.fillWidth: true
                active: !root.pooled && root.messageStatus === 0 && !root.controller.previewMode
                        && root.content.includes("```pini-open")
                visible: active && !!item?.supported
                sourceComponent: Design.ConversationAction {
                    controller: root.controller
                    content: root.content
                    identity: root.controller.currentSessionId + "/" + root.messageId
                }
            }
            Loader {
                id:proposalCard
                Layout.fillWidth:true
                active:root.messageStatus===0 && (root.content.includes("```pini-config") || root.content.includes("```pini-trigger")) && !!root.controller.teamRuntime
                visible:active && !!item?.hasProposal
                sourceComponent: Design.ConfigurationProposalCard {
                    controller: root.controller
                    messageId: root.messageId
                    onDisclosureRequested: rowDisclosure.arm()
                }
            }
            Design.MessageAttachments { visible: root.attachments.length > 0; Layout.fillWidth: true; attachments: root.attachments; onImageRequested: (image) => root.imageRequested(image) }
            readonly property alias deliveryItem: deliveryLoader.item
            Deliverable { id: deliveryLoader }
            RowLayout {
                visible: root.messageStatus !== 1
                Layout.leftMargin: Math.max(0,root.gutter - 8)
                spacing: 6
                Design.MessageActions {
                    pooled: root.pooled
                    text: root.delivery.summary && !root.expanded ? root.delivery.summary : root.content
                    onCopyRequested: (text) => root.controller.copyText(text)
                }
                Loader {
                    // 流式阶段不扫描全文。任务成果继续由专属阅读器核验权限和版本。
                    readonly property string prose: root.messageStatus === 0 && !root.delivery.task &&
                        !root.delivery.summary && root.content.length > 1600 && root.content.length <= 128 * 1024
                        ? assistantContent.longProse() : ""
                    // 沿用 WorkspaceMarkdownModel 的字符上限；超长消息继续使用完整时间线。
                    active: prose.length > 1600 && prose.length <= 128 * 1024
                    visible: active
                    id: longReply
                    sourceComponent: Design.LongMessageAction {
                        id: replyReader
                        controller: root.controller
                        identity: root.messageId
                        session: replyReader.controller?.currentSessionId || ""
                        source: longReply.prose
                        enabled: !root.pooled
                    }
                }
            }
        }
    }
}
