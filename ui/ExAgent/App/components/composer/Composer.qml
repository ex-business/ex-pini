pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import ExAgent.Chat
import "WallpaperIntent.js" as WallpaperIntent
import "ParticipationPresentation.js" as Presentation

ColumnLayout {
    id: root
    property string conversationHint: ""
    property var participationContext: ({})
    // 标签只依赖当前会话和运行时变化，无需每次切换都读取完整团队目录。
    property int participationRevision: 0
    Connections {
        target: root.controller.teamRuntime
        function onChanged() { ++root.participationRevision }
    }
    readonly property var participation: {
        // 和消息卡共用可读快照。标签恢复不能泄露已撤权的事项标题。
        if (controller.previewMode) return {}
        const revision = participationRevision
        const tag = controller.teamRuntime?.participationTag(controller.currentSessionId) || ({})
        if (!tag.request && !tag.expired) return {}
        if (participationContext.id !== (tag.request || tag.id) || participationContext.session !== controller.currentSessionId)
            return { unavailable: true }
        return tag
    }
    readonly property bool participationBlocked: !!participation.unavailable || !!participation.expired
    property bool textSendButton: false
    property bool showEngine: !textSendButton
    property string employeeName: ""
    property string employeeLabel: ""
    signal employeeRequested()
    required property QtObject controller
    property alias input: editor
    signal submitted()
    signal approvalRequested()
    spacing: 0
    function openPlanningAccess() { toolbar.openPlanningAccess() }
    readonly property bool canAppend: controller.agent.canQueue && !participationBlocked && !participation.request
        && !controller.previewMode && !controller.designCaptureBusy && !controller.designSelection.selector
        && !controller.agent.terminalAgent && !controller.agent.stopping && controller.projects.writable
    // 样例和真实会话分开保存附件。读图尚未完成时不得退回纯文本发送。
    readonly property string imageOwner: controller.previewMode
        ? "preview:" + JSON.stringify([controller.currentProjectId,controller.currentResourceId,controller.sessionTitle])
        : "session:" + controller.currentSessionId
    readonly property string imageRestriction: {
        if (!controller.projects.writable || (!controller.previewMode && !controller.currentSessionId))
            return "当前会话不可写"
        if (participationBlocked || participation.request || controller.agent.approval.token)
            return "审批与人工参与不支持图片，请先移除图片或结束审批"
        if (controller.designCaptureBusy || controller.designSelection.selector)
            return "不能同时发送图片和页面附件"
        // 终端续接、Pi、Claude CLI 和 ACP 的当前入口只传文字，不替用户切换模型。
        if (!controller.previewMode && (controller.agent.terminalAgent || [4,5,7].includes(controller.agent.account)))
            return "当前连接只支持文字，请选择支持图片的会话"
        return ""
    }
    readonly property bool hasPendingImages: images.hasImages || images.busy || !!images.errorText
    readonly property string imageHint: !images.hasImages ? ""
        : imageRestriction || (editor.text.trim().startsWith("/") ? "本地命令不能携带图片，请先移除图片" : "")
    function chooseImage() {
        if (imageRestriction) {
            planHint = imageRestriction
            return
        }
        images.choose()
    }
    function paste() {
        if (ChatImageDrafts.canPaste && (imageRestriction || images.busy)) {
            if (imageRestriction) planHint = imageRestriction
            return
        }
        if (!images.paste()) editor.paste()
    }
    property var localPlan: null
    property string planHint: ""
    function clearPlan() { localPlan = null; planHint = "" }
    function send(guide = false) {
        if (images.busy || images.errorText) return
        if (images.hasImages) {
            // 即时引导不能携带图片。发送前固定归属，预览转为新会话时仍仅清除原草稿。
            if (guide || imageHint || (controller.agent.busy && !canAppend)) return
            const target = imageOwner
            const fromPreview = controller.previewMode
            const original = editor.text
            const session = controller.currentSessionId
            const queued = controller.agent.busy
            const payload = ChatImageDrafts.payload(target)
            if (!payload.length || payload.length !== images.entries.length || target !== imageOwner ||
                session !== controller.currentSessionId || controller.agent.busy !== queued || original !== controller.draft) {
                planHint = "图片尚未就绪，草稿已保留"
                return
            }
            const accepted = queued ? controller.agent.queueImageInstruction(session, editor.text, payload)
                                    : controller.sendImageMessage(session, payload)
            if (!accepted) {
                // 预览转本地会话后，磁盘写入失败也留在同一份新草稿里，不串到下一个预览。
                if (fromPreview && !controller.previewMode && controller.currentSessionId &&
                        controller.draft === original && !controller.messages.totalCount)
                    ChatImageDrafts.move(target, "session:" + controller.currentSessionId)
                return
            }
            ChatImageDrafts.clear(target)
            if (queued) editor.forceActiveFocus()
            else submitted()
            return
        }
        // 本机指令不进模型、不排队，也不作为审批回复。改写草稿或切换会话立即撤销预览。
        const inputText = editor.text.trim()
        if (/^\/(外观|AI外观)(?:\s|$)/.test(inputText)) {
            if (participationBlocked || participation.request || guide || controller.agent.busy
                || controller.designCaptureBusy || controller.designSelection.selector || controller.previewMode) {
                planHint = "请先结束当前操作，再设置外观"
                return
            }
            if (inputText.startsWith("/外观")) {
                localPlan = WallpaperIntent.local(inputText)
                planHint = localPlan ? "" : "例如 /外观 聊天 极光 微光粒子 密度48 速度100 大小4 磨砂30 渐变"
                return
            }
            if (!controller.agent.account || controller.agent.terminalAgent) {
                planHint = "请在已配置模型的普通会话中使用 AI 外观"
                return
            }
            if (!inputText.startsWith("/AI外观 ") || /(?:https?:|file:|[a-zA-Z]:[\\/]|\/|\\)/.test(inputText.slice(5))) {
                planHint = "仅描述视觉偏好，图片请在本机选择"
                return
            }
        }
        if (participationBlocked) return
        // 忙碌时回车只排队，立即引导必须显式点击；停止始终独立。
        if (controller.agent.busy) {
            if (canAppend && controller.agent.appendInstruction(controller.currentSessionId, editor.text, guide))
                editor.forceActiveFocus()
        } else if (!guide && controller.sendMessage()) submitted()
    }
    function setPrompt(prompt: string) {
        controller.draft = prompt
        editor.forceActiveFocus()
    }
    Design.NativeAgentSettings { id: nativeSettings; controller: root.controller }
    Design.AccountProfilesDialog { id: profileSettings; controller: root.controller }
    onVisibleChanged: if (!visible && controller.prFollow.following) prFollow.clearFollow()
    Design.PrFollowDialog { id: prFollow; controller: root.controller; toolbarVisible: root.visible }
    Design.ModelRelayDialog { id: relay; controller: root.controller }
    property string failedReturn: ""
    readonly property var relayInfo: visible && controller.currentSessionId ? controller.relayContext() : ({})
    Design.DialogAction {
        visible: !!root.relayInfo.origin
        quiet: true
        text: Design.UiText.get("返回原会话")
        onClicked: {
            const id = root.controller.currentSessionId
            root.failedReturn = root.controller.returnFromRelay(id) ? "" : id
        }
        enabled: root.failedReturn !== root.controller.currentSessionId
    }
    Design.InterfaceLabel {
        visible: !!root.failedReturn && root.failedReturn === root.controller.currentSessionId
        text: Design.UiText.get("原会话当前不可用")
        color: Design.Theme.danger
    }
    Design.AgentSettings { id: agentSettings; controller: root.controller }
    Connections {
        target: root.controller
        function onSessionChanged() { root.failedReturn = ""; root.clearPlan() }
        function onDraftChanged() { if (editor.text !== root.controller.draft) editor.text = root.controller.draft }
    }
    Label {
        visible: root.controller.agent.busy && !root.canAppend && !root.controller.agent.stopping
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        font.pixelSize: Design.Theme.captionSize
        color: Design.Theme.secondary
        text: Design.UiText.get("当前回合不支持追加，输入将保留为草稿。")
    }
    Design.InterfaceLabel {
        visible: !!root.imageHint || !!root.planHint
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        font.pixelSize: Design.Theme.captionSize
        text: Design.UiText.get(root.imageHint || root.planHint)
        color: Design.Theme.secondary
    }
    Loader {
        Layout.fillWidth: true
        active: !!root.localPlan
        visible: active
        sourceComponent: Design.WallpaperProposal {
            plan: root.localPlan
            identity: root.controller.currentSessionId + editor.text
            onFinished: applied => {
                root.clearPlan()
                if (applied) root.setPrompt("")
                else editor.forceActiveFocus()
            }
        }
    }
    Design.FollowUpQueue {
        Layout.fillWidth: true
        agent: root.controller.agent
        session: root.controller.currentSessionId
    }
    Rectangle {
        id: composerSurface
        Layout.fillWidth: true
        implicitHeight: inputColumn.implicitHeight + 16
        radius: Design.Theme.composerRadius
        color: Design.Theme.tokens.composer
        border.width: 1
        border.color: editor.activeFocus ? Design.Theme.accent : Design.Theme.tokens.composerBorder
        Behavior on border.color {
            enabled: Design.Theme.motionEnabled && Design.InteractionMotion.allowed
            ColorAnimation { duration: 140; easing.type: Easing.OutCubic }
        }
        ColumnLayout {
            id: inputColumn
            visible: true
            x: 12; y: 8
            width: parent.width - 24
            spacing: 4
            RowLayout {
                Layout.fillWidth: true
                visible: root.controller.designCaptureBusy || !!root.controller.designSelection.selector
                spacing: 6
                Design.Icon { name: "select"; Layout.preferredWidth: 16; Layout.preferredHeight: 16 }
                Text {
                    Layout.fillWidth: true
                    text: root.controller.designCaptureBusy ? Design.UiText.get("正在准备页面截图…") : root.controller.designSelection.selector || ""
                    color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize; textFormat: Text.PlainText; elide: Text.ElideMiddle
                }
                Design.IconButton { iconName: "close"; iconSize: 16; implicitHeight: 32; implicitWidth: 32; tooltip: Design.UiText.get("移除页面附件"); onClicked: root.controller.clearDesignSelection() }
            }
            Pane {
                visible: !!root.participation.request || root.participationBlocked
                Layout.fillWidth:true
                Layout.minimumWidth: 0
                padding:4
                background:Rectangle {radius:Design.Theme.controlRadius;color:Design.Theme.selected}
                contentItem:RowLayout {
                    spacing:8
                    Design.Icon { name: "participation"; color: Design.Theme.accent; Layout.preferredWidth: 20; Layout.preferredHeight: 20 }
                    Label { text: Presentation.tag(root.participation, key => Design.UiText.get(key)); color: root.participationBlocked ? Design.Theme.warning : Design.Theme.accent; Layout.minimumWidth: 0; font.pixelSize: Design.Theme.captionSize; Layout.fillWidth: true; elide: Text.ElideRight; textFormat: Text.PlainText }
                    Design.DialogAction { quiet: true; text: Design.UiText.get("取消标记"); onClicked: { if (root.controller.teamRuntime.clearParticipationTag(root.controller.currentSessionId)) editor.forceActiveFocus() } }
                }
            }
            Design.ImageDraftStrip {
                id: images
                owner: root.imageOwner
                accepting: !root.imageRestriction
                onAdded: {
                    root.clearPlan()
                    editor.forceActiveFocus()
                }
            }
            ScrollView {
                id: inputScroll
                // 换行宽度由外层决定，避免草稿文本反向撑开滚动区。
                Layout.preferredWidth: 0
                contentWidth: availableWidth
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(240, Math.max(28, editor.implicitHeight))
                clip: true
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                TextArea {
                    readOnly: !root.controller.projects.writable
                    id: editor
                    implicitWidth: 0
                    function clearSelection() { deselect() }
                    onActiveFocusChanged: if (activeFocus) SelectionCoordinator.activate(null)
                    objectName: "chatComposer"
                    placeholderText: root.controller.agent.busy && root.canAppend ? Design.UiText.get("追加指令，回车排队…") : root.controller.agent.terminalAgent ? (root.controller.agent.nativeAvailable ? Design.UiText.get("发送给") + " " + root.controller.agent.terminalAgent : Design.UiText.get("在终端中继续此会话，输入内容保留为草稿")) : root.conversationHint ? root.conversationHint : root.controller.previewMode ? Design.UiText.get("输入消息，开始本地聊天") : root.controller.agent.account === 0 ? Design.UiText.get("输入本地聊天消息") : root.controller.agent.account === 7 ? Design.UiText.get("向 ACP Agent 发送消息") : root.controller.agent.account === 6 ? Design.UiText.get("向模型 API Agent 发送消息") : root.controller.agent.account === 3 ? Design.UiText.get("向 OpenAI API Agent 发送消息") : Design.UiText.get("向 Codex 发送消息")
                    placeholderTextColor: Design.Theme.muted
                    text: root.controller.draft
                    color: Design.Theme.text
                    selectionColor: Design.Theme.selected
                    font.family: Design.Theme.font
                    font.pixelSize: Design.Theme.bodySize
                    wrapMode: TextEdit.Wrap
                    selectByMouse: true
                    topPadding: 3
                    bottomPadding: 4
                    leftPadding: 0
                    rightPadding: 0
                    background: Item {}
                    Accessible.name: "聊天输入框"
                    onTextChanged: {
                        root.clearPlan()
                        if (text !== root.controller.draft) root.controller.draft = text
                    }
                    // 仅接管图片快捷键，纯文本仍由原生编辑器处理撤销、选区和输入法。
                    Keys.onShortcutOverride: event => {
                        if (event.matches(StandardKey.Paste) && ChatImageDrafts.canPaste) event.accepted = true
                    }
                    Keys.onPressed: event => {
                        if (event.matches(StandardKey.Paste) && ChatImageDrafts.canPaste) {
                            root.paste()
                            event.accepted = true
                        }
                    }
                    // 中文输入法正在组词时让 Enter 确认候选，不能误发送。
                    Keys.onReturnPressed: (event) => {
                        if (!inputMethodComposing && !(event.modifiers & Qt.ShiftModifier)) {
                            root.send()
                            event.accepted = true
                        } else event.accepted = false
                    }
                    Keys.onEnterPressed: (event) => {
                        if (!inputMethodComposing && !(event.modifiers & Qt.ShiftModifier)) {
                            root.send()
                            event.accepted = true
                        } else event.accepted = false
                    }
                }
            }
            Label {
                visible: root.controller.agent.busy && (root.controller.agent.stopping || !!root.controller.agent.approval.token)
                text: root.controller.agent.stopping ? "正在停止…" : "等待你批准操作"
                color: Design.Theme.secondary
                font.pixelSize: Design.Theme.captionSize
            }
            Label { visible: root.controller.agent.contextLabel.length > 0; text: root.controller.agent.contextLabel }
            ColumnLayout {
                Layout.fillWidth: true
                visible: root.visible && !!root.controller.agent.approval.token
                Label {
                    Layout.fillWidth: true; textFormat: Text.PlainText; wrapMode: Text.Wrap
                    text: root.visible ? root.controller.agent.approval.detail || "" : ""
                    maximumLineCount: 5; elide: Text.ElideRight
                }
                RowLayout {
                    Design.DialogAction { text: "查看审批详情"; onClicked: root.approvalRequested() }
                    Design.DialogAction { text: "拒绝"; onClicked: root.controller.agent.decide(root.controller.agent.approval.token, false) }
                }
            }
            Design.ComposerToolbar {
                id: toolbar
                controller: root.controller
                onAccessSelected: editor.forceActiveFocus()
                textSendButton:root.textSendButton
                showEngine:root.showEngine
                employeeName: root.employeeName
                employeeLabel: root.employeeLabel
                onEmployeeRequested: root.employeeRequested()
                agent: root.controller.agent
                configurable: root.visible && root.controller.projects.writable && !root.controller.previewMode
                onSettingsRequested: { if(root.controller.agent.terminalAgent)nativeSettings.open();else agentSettings.open() }
                relayAvailable: !!root.relayInfo.session
                onRelayRequested: relay.begin()
                employeeChat: prFollow.employeeSession
                onPrRequested: prFollow.open()
                followingPr: prFollow.following
                prDecision: prFollow.decision
                onProfilesRequested: profileSettings.open()
                Layout.fillWidth: true
                hasImages: images.hasImages || images.busy || !!images.errorText
                hasText: !images.busy && !images.errorText && (images.hasImages ? !root.imageHint
                         : !root.participationBlocked && editor.text.trim().length > 0 && !root.controller.designCaptureBusy)
                canAttach: images.canAdd
                onAttachRequested: root.chooseImage()
                canPaste: editor.canPaste || (images.canAdd && ChatImageDrafts.canPaste)
                canAppend: root.canAppend
                onGuideRequested: root.send(true)
                onSendRequested: root.send()
                onPasteRequested: root.paste()
                onNewChatRequested: root.controller.newSession()
                onPreviewRequested: root.controller.showPreview()
                onLongPreviewRequested: root.controller.showLongPreview()
            }
        }
    }
    Text {
        visible: false
        Layout.alignment: Qt.AlignHCenter
        text: root.controller.previewMode ? "展示样例 · 输入消息将创建本地聊天" : "Enter 发送  ·  Shift + Enter 换行  ·  会话保存在本机"
        color: Design.Theme.muted
        font.pixelSize: Design.Theme.badgeSize
    }
}
