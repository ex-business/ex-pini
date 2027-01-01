pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

ColumnLayout {
    id: root
    property string speakerName: ""
    property string speakerPosition: ""
    required property QtObject controller
    // 插件通过 QObject 接口注入，运行时实例提供会话方法。
    readonly property var runtime:controller.teamRuntime
    required property string identityKey
    required property var loadContexts
    required property var openContext
    // 由归属页面明确启用直接打开，普通员工入口保留原有行为。
    property bool openOnContextSelection: false
    property bool rememberContextSelection: false
    property bool compactContextSelection: false
    property bool showPeople: false
    property bool teamSetupAvailable: false
    property bool compactStart: false
    // 已有团队树时按需选择执行身份。显式切换员工始终显示授权列表，不自动选人。
    property bool foldRecipients: false
    property bool recipientsOpen: false
    // 授权失效时仍可收起名单阅读其他已授权的交付；必须重新选人，不能退回默认助手发送。
    readonly property bool deliveryStart: compactStart && !!startHistory
    // 已有交付消息时使用就地弹层，打开名单不卸载历史、不重置滚动或草稿。
    readonly property bool recipientPopup: deliveryStart && foldRecipients && teamSetupAvailable
    readonly property bool showChoices: !recipientPopup && choosing && (!foldRecipients || recipientsOpen || (needsSelection && !deliveryStart))

    property bool inlinePeople: false
    readonly property bool inlineChooser: inlinePeople && inputReady && !!sessionId &&
                                          (controller.agent.account !== 0 || controller.agent.nativeAvailable)
    property bool requireExplicitStart: false
    property var restoreWorkspace: null
    property bool needsSelection: false
    function releaseSelection() {
        // 主窗口也持有当前会话。仅解除本面板仍持有的选择，避免标题栏或返回操作继续暴露旧正文。
        if (!visible || !sessionId || sessionId !== controller.currentSessionId) return
        const previous = selecting
        selecting = true
        try { controller.openProject(controller.currentProjectId, controller.currentWorkspaceId) }
        finally { selecting = previous }
    }
    function chooseAgain() {
        feedbackBinding = ""
        releaseSelection()
        needsSelection = true
        if (compactStart) recipientsOpen = true
        bindingId = ""
        sessionId = ""
        attemptedInitialContext = ""
    }
    // 有历史或已选任职时尊重原选择，新讨论默认使用本机助手。
    readonly property var setupContext: contexts.find(c => c.setup === 1)
    readonly property bool setup: !(compactStart && needsSelection) && !!setupContext && (!bindingId || bindingId === setupContext.binding)
    // 切项目时任职列表会先清空再更新，不能沿用上一项目的模型提示或收件人。
    readonly property string setupHint: setup && setupContext?.model ? setupContext.model + " · " + Design.UiText.get("中等推理") : ""
    readonly property bool choosing: (!compactStart || !setup || needsSelection) && showPeople && !sessionId && contexts.length > 0 && (!setup || contexts.length > 1)
    property bool planningModes: false
    function prepareAccess() {
        if (!setup || !setupContext?.binding || !planningModes || !visible || !controller.projects.writable || start.importing) return
        const key = identityKey
        // 首次点击权限才打开本项目助手，已有草稿或消息时保留临时文字待用户合入。
        choosePerson(setupContext.binding)
        const target = sessionId
        if (!target || identityKey !== key || !setup || controller.currentSessionId !== target) return
        if (start.hasInput && !controller.draft && !controller.messages.totalCount && inputReady)
            transferDraft(key, target, false)
        Qt.callLater(() => {
            if (root.visible && key === root.identityKey && target === root.sessionId &&
                root.controller.currentSessionId === target && composer.enabled) composer.openPlanningAccess()
        })
    }
    // 用户先在主会话输入意见，只有点击发送后才进入该需求的已授权对话。
    property string feedbackBinding: ""
    function prepareFeedback(binding) {
        if (!visible || !controller.projects.writable || !binding) return
        recipientsOpen = false
        feedbackBinding = binding
        start.focusEditor()
    }
    // 选人或创建会话后再次核对归属。目标已有图片时不合并，避免发出未确认的附件。
    function transferDraft(key, target, append) {
        if (!visible || !key || identityKey !== key || !target || sessionId !== target ||
                controller.currentSessionId !== target || !inputReady || !controller.projects.writable ||
                start.importing || !start.hasInput || (!append && controller.draft)) return false
        const dest = "session:" + target
        if (ChatImageDrafts.busy(dest) || (!append && ChatImageDrafts.previews(dest).length)) return false
        const source = "start:" + key
        const text = start.draft
        const next = append && controller.draft ? controller.draft + (text ? "\n\n" + text : "") : text
        const movingImages = start.hasImages
        if (movingImages && !ChatImageDrafts.move(source, dest)) {
            failure = Design.UiText.get("接收会话已有图片，请先处理原草稿。")
            return false
        }
        if (controller.draft !== next) controller.draft = next
        if (controller.currentSessionId !== target || controller.draft !== next) {
            if (movingImages) ChatImageDrafts.move(dest, source)
            return false
        }
        start.save(key, "")
        return true
    }
    function sendSetup() {
        if ((!setup && !feedbackBinding) || !visible || !controller.projects.writable || !start.hasInput || start.importing) return
        const key = identityKey
        const text = start.draft
        // 点击发送才创建首个模型会话。并发恢复到有历史或已有草稿的会话时只允许手动合入。
        const recipient = feedbackBinding || setupContext?.binding
        if (!recipient) return
        feedbackBinding = ""
        choosePerson(recipient)
        if (!visible || identityKey !== key || bindingId !== recipient || !sessionId || controller.currentSessionId !== sessionId ||
                controller.draft || controller.messages.totalCount || !inputReady || !controller.agent.account) return
        const target = sessionId
        const withImages = start.hasImages
        if (start.draft !== text || !transferDraft(key, target, false)) return
        if (!withImages) {
            composer.send()
            return
        }
        // 首次建会话时，宿主已切换，编辑器的附件归属还要等桌面通知。不能在旧输入框上降级为纯文字发送。
        const revision = ChatImageDrafts.revision
        Qt.callLater(() => {
            if (!root.visible || root.identityKey !== key || root.bindingId !== recipient ||
                    root.sessionId !== target || root.planner.currentSessionId !== target ||
                    root.planner.agent.busy || root.planner.messages.totalCount || !root.inputReady ||
                    !composer.enabled || root.planner.draft !== text || revision !== ChatImageDrafts.revision) return
            if (composer.imageOwner !== "session:" + target || !composer.hasPendingImages || composer.input.text !== text) {
                root.failure = Design.UiText.get("图片已保留在输入框，请确认后发送。")
                return
            }
            composer.send()
        })
    }
    readonly property var selectedContext: contexts.find(c => c.binding === bindingId)
    // 只允许显式选中的任职开始新会话，项目浏览和权限轮询都不得创建空会话。
    function choosePerson(binding, requireUnique = false) {
        if (!binding || !visible || !controller.projects.writable) return
        const owner = identityKey
        const current = loadContexts()
        if (!visible || owner !== identityKey) return
        contexts = current
        if (!current.some(c => c.binding === binding)) {
            chooseAgain()
            failure = Design.UiText.get("员工会话授权已失效，请重新选择有效任职。")
            return
        }
        // 点击员工到打开会话之间可能新增任职，此时退回选择器，不能替用户选项目。
        if (requireUnique && current.length !== 1) {
            chooseAgain()
            return
        }
        needsSelection = false
        bindingId = binding
        attemptedInitialContext = identityKey + ":" + binding
        openConversation()
        if (sessionId) {
            const target = sessionId
            Qt.callLater(() => root.focusDraft(target))
        }
    }
    property var selectedContexts: ({})
    property string attemptedInitialContext: ""
    property string contextPlaceholder: Design.UiText.get("选择项目与任职上下文")
    property string contextLabel: Design.UiText.get("员工会话上下文")
    property string openLabel: Design.UiText.get("打开员工会话")
    property string restoreLabel: Design.UiText.get("恢复员工会话")
    property string heading: Design.UiText.get("员工主会话")
    property string emptyDescription: Design.UiText.get("选择任职上下文后打开会话。消息与草稿独立保存，任务执行记录在参与会话中查看。")
    property string unavailableDescription: Design.UiText.get("请先在团队配置中绑定项目、工作区和账号。已有任务记录仍可在参与会话中查看。")
    property string readonlyDescription: Design.UiText.get("只读会话 · 执行任务和更改配置需另行确认")
    property string composerHint: ""
    property Component introduction: null
    property Component planningGuide: null
    property var recoverPromotion: null
    // 仅在项目助手空闲且没有其他待发送内容时，才允许点击引导直接发起只读追问。
    // 桌面注入的是运行时代理，不能强转为宿主进程中的 ChatController。
    readonly property var planner: controller
    readonly property bool canAskPlanner: !!planner && !!planningGuide && setup && visible && composer.visible &&
        composer.enabled && planner.projects.writable && !planner.agent.busy && !planner.agent.stopping &&
        !planner.agent.approval.token && !composer.participationBlocked && !composer.participation.request &&
        !planner.designCaptureBusy && !planner.designSelection.selector && !planner.previewMode &&
        !planner.draft && !composer.input.text && !composer.hasPendingImages && !start.hasInput && !start.importing
    function askPlanner(session, prompt) {
        if (!canAskPlanner || !session || session !== sessionId || session !== planner.currentSessionId) return
        // 有工作区写入授权时只填入草稿，由用户再次审阅和发送。
        if (runtime.planningAccess(session).mode !== 0) {
            appendDraftReference(prompt)
            return
        }
        planner.draft = prompt
        if (session === planner.currentSessionId && session === sessionId && planner.draft === prompt &&
                !planner.agent.busy && !composer.hasPendingImages) composer.send()
    }
    property Component conversationDetail: null
    signal detailSubmitted()
    property Component reportFeed: null
    property string emptyConversationTitle: ""
    property string emptyConversationDescription: ""
    property var contexts: []
    property string bindingId: ""
    property string sessionId: ""
    readonly property bool inputReady: (contexts.find(c=>c.binding===bindingId)?.ready ?? 1)!==0
    property string failure: ""
    property bool selecting: false
    property bool migratingIdentity:false
    function preserveIdentity(change) {
        migratingIdentity = true
        try { change() }
        finally {
            migratingIdentity = false
            // 需求归档后若已切走，由再次显示时的授权复核接管。
            Qt.callLater(() => { if (root.visible) root.refresh() })
        }
    }
    signal fileRequested(string path)
    signal imageRequested(var image)
    signal approvalRequested()
    signal teamRequested()
    property string deliveryProject: ""
    signal deliveryOpened(string project, string requirement)
    spacing: 12

    // 文档引用只追加到已授权的当前会话草稿，不恢复其他会话，也不触发模型或审批。
    function focusDraft(targetSession) {
        // 弹层关闭后再次核对会话和权限，避免切换上下文时把焦点交给另一位员工。
        if (visible && sessionId === targetSession && controller.currentSessionId === targetSession
                && inputReady && controller.projects.writable)
            composer.input.forceActiveFocus()
    }

    function appendDraftReference(text) {
        if (!text || !sessionId || controller.currentSessionId !== sessionId
                || !inputReady || !controller.projects.writable) return false
        const targetSession = sessionId
        controller.draft = controller.draft + (controller.draft.length ? "\n\n" : "") + text
        Qt.callLater(() => {
            root.focusDraft(targetSession)
        })
        return true
    }

    function refresh() {
        const next=identityKey && typeof loadContexts === "function" ? loadContexts() : []
        // 正式需求接管原会话时，刷新可能先于会话升级通知。先校验新归属，再按撤权逻辑清理。
        if (sessionId && recoverPromotion && !next.some(c => c.binding === bindingId && c.session === sessionId)
                && recoverPromotion()) return
        // 无授权变化时保留选择器模型，周期复核不能打断正在打开的下拉列表。
        if(JSON.stringify(contexts)!==JSON.stringify(next))contexts=next
        // 多项目任职不擅自选择上下文；仅有一个时可直接恢复长期会话。
        if (!contexts.some(c => c.binding === bindingId)) {
            // 授权被收回时，不能把另一名员工的会话自动放到原员工输入框中。
            if (bindingId && (sessionId || showPeople)) {
                chooseAgain()
                failure = Design.UiText.get("员工会话授权已失效，请重新选择有效任职。")
            }
            if (needsSelection) return
            // 只恢复本归属中已成功打开且仍授权的身份，不能替用户跨项目选人。
            const remembered = rememberContextSelection ? selectedContexts[identityKey] : ""
            // 启动时严格匹配原工作区，空值也须相同。手动进入项目仍可选择任一已授权员工。
            const workspace = restoreWorkspace ?? controller.currentWorkspaceId
            const linked = showPeople ? contexts.filter(c => c.session &&
                    (c.setup === 1 || !requireExplicitStart || (restoreWorkspace === null && !workspace) || c.workspace === workspace)) : []
            const restored = requireExplicitStart ? linked.find(c => c.lastSelected) : null
            // 仅有一条可读历史时可直接续接。多条历史保留明确选择，不按排列顺序猜测。
            bindingId = (requireExplicitStart ? linked : contexts).some(c => c.binding === remembered) ? remembered
                        : restored ? restored.binding
                        : linked.length === 1 ? linked[0].binding
                        : contexts.length === 1 && !requireExplicitStart ? contexts[0].binding : ""
            sessionId = ""
        }
        const existing = contexts.find(c => c.binding === bindingId)?.session || ""
        if (!existing && sessionId) {
            chooseAgain()
            return
        }
        const initialKey = identityKey + ":" + bindingId
        // 已创建身份但模型配置失败也停止自动重试，保留按钮供用户明确重试。
        if (openOnContextSelection && attemptedInitialContext === initialKey && failure) return
        // 只尝试一次创建：轮询授权不能反复重试失败，也不能触发任何模型执行。
        if (!existing && !setup && !requireExplicitStart && openOnContextSelection && visible && bindingId
                && contexts.find(c => c.binding === bindingId)?.ready === 1
                && controller.projects.writable && attemptedInitialContext !== initialKey) {
            attemptedInitialContext = initialKey
            openConversation()
        }
        if (existing) {
            // 自动恢复也经过宿主授权入口，不以本地历史标识绕过当前读取权限。
            if (visible && (sessionId!==existing || controller.currentSessionId!==existing)) {
                if (openOnContextSelection) attemptedInitialContext = initialKey
                openConversation()
            }
        }
    }
    function openConversation() {
        if (!bindingId) return
        selecting=true
        try {
            const result = openContext(bindingId)
            failure = result.error || ""
            if (!result.session) releaseSelection()
            sessionId = result.session || ""
            // 重新授权并成功恢复后，先前的拒绝提示已失效；失败历史仍保留在原记录中。
            if(sessionId) {
                controller.clearError()
                if (rememberContextSelection) selectedContexts = Object.assign({}, selectedContexts, {[identityKey]: bindingId})
            }
        } finally { selecting=false }
    }
    onIdentityKeyChanged: {
        feedbackBinding = ""
        recipientsOpen = false
        if (migratingIdentity) return
        if (showPeople) releaseSelection()
        needsSelection = false
        bindingId = ""; sessionId = ""; failure = ""; attemptedInitialContext = ""
        // 导航先设置归属再显示页面。隐藏时只清旧身份，显示时再同步读取并核对授权。
        if (visible) refresh()
        else contexts = []
    }
    onVisibleChanged: {
        if (!visible) feedbackBinding = ""
        authorizationRefresh.stop()
        if (visible) { refresh(); Qt.callLater(root.syncTranscript) }
    }
    // 每个渲染实例独立清理旧选区、锚点与惯性，切换员工不能沿用上一会话的滚动状态。
    onSessionIdChanged: {
        if (sessionId) { recipientsOpen = false; feedbackBinding = "" }
        Qt.callLater(root.syncTranscript)
    }
    Connections {
        target:root.runtime
        function onChanged() {if(root.visible)authorizationRefresh.restart()}
    }
    Timer {id:authorizationRefresh;interval:160;onTriggered:root.refresh()}
    // 授权目录可由其他窗口修改；可见时定期复核，不能只等运行任务事件。
    Timer {interval:2000;repeat:true;running:root.visible&&!!root.identityKey;onTriggered:root.refresh()}
    // 归属变化与控制器切换可能在同一轮发生，只恢复最终可见的会话。
    function syncTranscript() {
        if (visible && sessionId && controller.currentSessionId === sessionId)
            transcript.resetForSession()
    }
    Connections {
        target:root.controller
        function onSessionChanged() { Qt.callLater(root.syncTranscript) }
    }
    Component.onCompleted: if (visible) refresh()
    RowLayout {
        visible:!root.setup && !root.inlineChooser && !root.choosing && (root.contexts.length>1 || !root.sessionId) && (!root.showPeople || root.contexts.length>0)
        Layout.fillWidth: true
        Item {visible:root.compactContextSelection && !!root.sessionId;Layout.fillWidth:true}
        Design.DialogSelect {
            id:contextSelector
            Layout.fillWidth: !root.compactContextSelection || !root.sessionId
            Layout.preferredWidth: root.compactContextSelection && !!root.sessionId ? Math.min(root.width,360) : -1
            Layout.minimumWidth:0
            model: [{binding:"",label:root.showPeople ? Design.UiText.get("切换员工") : root.contextPlaceholder}].concat(root.contexts)
            textRole: "label"
            // 紧凑入口显示项目与员工，完整工作区仍保留在下拉选项和悬停提示中。
            displayText: root.compactContextSelection && root.sessionId
                         ? (root.contexts.find(c=>c.binding===root.bindingId)?.label || root.contextPlaceholder).replace(/ \/ .* · /, " · ")
                         : currentText
            ToolTip.visible: hovered
            ToolTip.text: root.contexts.find(c=>c.binding===root.bindingId)?.label || root.contextPlaceholder
            ToolTip.delay:500
            // 语言重建占位项时 ComboBox 会重置索引；按稳定绑定ID恢复，不改实际会话或草稿。
            function restoreSelection() {
                currentIndex=Qt.binding(() => Math.max(0, root.contexts.findIndex(c=>c.binding===root.bindingId)+1))
            }
            onModelChanged:Qt.callLater(restoreSelection)
            currentIndex: Math.max(0, root.contexts.findIndex(c => c.binding === root.bindingId) + 1)
            Accessible.name: root.contextLabel
            onActivated: index => {
                if (root.showPeople && index > 0) {
                    root.choosePerson(root.contexts[index-1].binding)
                    return
                }
                if (root.showPeople) {
                    root.chooseAgain()
                    contextSelector.restoreSelection()
                    return
                }
                root.needsSelection=false
                root.bindingId=index>0?root.contexts[index-1].binding:""
                root.sessionId=""; root.failure=""; root.attemptedInitialContext=""
                root.refresh()
            }
        }
        Design.DialogAction {
            visible:(!root.openOnContextSelection || !!root.failure) && (!root.sessionId || root.controller.currentSessionId!==root.sessionId)
            text: root.sessionId ? root.restoreLabel : root.openLabel
            enabled: !!root.bindingId && root.controller.projects.writable
            onClicked: root.openConversation()
        }
    }
    Design.InterfaceLabel {
        visible: !!root.failure || !!root.controller.errorMessage || !root.inputReady
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        text: Design.UiText.error(root.failure || root.controller.errorMessage || Design.UiText.get("模型配置已变化，当前会话仅保留历史；请在任职配置中重新绑定后继续。"))
        color: Design.Theme.warning
    }
    property string guidePrompt: ""
    property var conversationStarters: []
    property alias startPane: start
    // 尚无会话时也可阅读项目动态；选择员工、撤权或出现真实会话时立即让出阅读区。
    property Component startHistory: null
    Loader {
        id: history
        transform: Design.EntranceMotion { stationary: true; id: historyMotion; targetItem: history; ready: history.status === Loader.Ready; contentKey: root.identityKey }
        opacity: historyMotion.contentOpacity
        // 有交付记录时，未选接收人也可先阅读。身份选择与记录共用高度，避免挤掉输入区。
        active: root.visible && !root.sessionId && (root.setup || root.compactStart) &&
                !root.showChoices && !!root.startHistory
        visible: active
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 0
        sourceComponent: root.startHistory
    }
    Design.ConversationStart {
        id: start
        guide: root.guidePrompt
        compactEditor: root.deliveryStart
        // 弹层绑定按钮坐标，不作为纵向布局的子项参与高度分配。
        recipientMenu: Popup {
            id: recipients
            parent: start.chooserAnchor
            // 弹层自身会在 Esc 或点外部时更新 visible，不能与触发按钮相互绑定。
            readonly property bool requested: root.recipientPopup && root.recipientsOpen && root.choosing &&
                start.visible && start.chooserAnchor.visible
            onRequestedChanged: if (requested) open(); else close()
            Component.onCompleted: if (requested) open()
            focus: true
            modal: false
            dim: false
            margins: 8
            padding: 8
            // 按输入区上边缘定位，带图片的草稿也不会被名单遮住。
            function alignAboveEditor() {
                if (parent) y = Math.round(start.mapToItem(parent,0,0).y - height - 6)
            }
            onAboutToShow: alignAboveEditor()
            onHeightChanged: if (visible) alignAboveEditor()
            implicitWidth: Math.min(people.distinguish ? 308 : 248, Math.max(1, root.width - 8))
            implicitHeight: Math.min(Math.max(1,root.height - start.height + parent.height - 14),
                             16 + Math.min(5,root.contexts.length) * (people.rowHeight + 2))
            closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
            onAboutToHide: if (requested) root.recipientsOpen = false
            enter: Transition {
                NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Design.Theme.motionEnabled && Design.InteractionMotion.allowed ? 120 : 0; easing.type: Easing.OutCubic }
            }
            exit: Transition {
                NumberAnimation { property: "opacity"; to: 0; duration: Design.Theme.motionEnabled && Design.InteractionMotion.allowed ? 80 : 0 }
            }
            background: Rectangle {
                radius: 12
                color: Design.Theme.panelGlass
                border.color: Design.Theme.border
            }
            contentItem: Design.ConversationEntryList {
                id: people
                compact: true
                Accessible.name: Design.UiText.get("选择接收人")
                title: ""
                description: ""
                contexts: recipients.visible && root.choosing ? root.contexts : []
                enabled: start.writable && root.recipientsOpen
                // 只走原任职复核与会话打开路径，选择操作不发送草稿。
                onChosen: binding => root.choosePerson(binding)
            }
        }
        chooserAvailable: root.foldRecipients && root.choosing && (!root.needsSelection || root.deliveryStart)
        chooserVisible: root.recipientPopup ? recipients.visible : root.showChoices
        onToggleChooser: root.recipientsOpen = !root.recipientsOpen
        visible: root.teamSetupAvailable && !root.sessionId && !!root.identityKey
        Layout.fillWidth: true
        Layout.maximumWidth: Design.ChatPreferences.textWidth
        Layout.alignment: Qt.AlignHCenter
        Layout.fillHeight: !root.showChoices && !history.active
        Layout.preferredHeight: root.deliveryStart ? implicitHeight : history.active ? 160 + imageHeight : root.showChoices ? 192 + imageHeight : -1
        deliveryRuntime: root.runtime
        deliveryProject: root.deliveryProject
        onDeliveryOpened: (project,requirement) => root.deliveryOpened(project,requirement)
        scope: root.identityKey
        writable: root.controller.projects.writable
        title: history.active || root.deliveryStart ? "" : root.emptyConversationTitle || root.heading
        hint: root.composerHint || Design.UiText.get("描述你想完成的目标…")
        note: root.feedbackBinding ? Design.UiText.get("意见仅用于讨论，不会批准流程") : root.setup ? root.setupHint
            : root.choosing ? Design.UiText.get("选择接收人后，在会话中确认发送。")
            : Design.UiText.get("临时草稿仅在本窗口保留，暂未发送。")
        action: root.feedbackBinding || root.setup ? Design.UiText.get("发送") : root.choosing ? "" : Design.UiText.get("配置项目团队")
        sendMode: !!root.feedbackBinding || root.setup
        accessEnabled: root.planningModes && root.setup
        onAccessRequested: root.prepareAccess()
        onRequested: root.feedbackBinding || root.setup ? root.sendSetup() : root.teamRequested()
    }
    Design.ConversationEntryList {
        visible: root.showChoices
        enabled: root.controller.projects.writable
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.maximumWidth: Design.ChatPreferences.textWidth
        Layout.alignment: Qt.AlignHCenter
        Layout.minimumHeight: 0
        contexts: root.showChoices ? root.contexts : []
        title: root.teamSetupAvailable ? "" : root.emptyConversationTitle || root.heading
        description: Design.UiText.get("选择一位数字员工，开始或继续对话。")
        onChosen: binding => root.choosePerson(binding)
    }
    Design.WorkbenchEmptyState {
        visible: !root.sessionId && !root.choosing && !start.visible
        Layout.fillWidth: true
        prominent: root.teamSetupAvailable && !root.contexts.length
        iconName: prominent ? "team" : "folder"
        Layout.fillHeight: prominent
        actionText: root.showPeople && (root.teamSetupAvailable || root.requireExplicitStart) && !root.contexts.length ? Design.UiText.get("配置项目团队") : ""
        onActionRequested: root.teamRequested()
        heading: root.contexts.length ? root.heading : Design.UiText.get(root.teamSetupAvailable ? "还没有可用的数字员工" : "尚未绑定执行上下文")
        description: root.contexts.length ? root.emptyDescription : root.teamSetupAvailable
            ? Design.UiText.get("在团队中绑定此项目，并检查员工的项目权限、工作区和账号。") : root.unavailableDescription
    }
    ColumnLayout {
        visible:!root.conversationDetail && !!root.sessionId && root.controller.currentSessionId===root.sessionId && root.controller.messages.totalCount===0 && !!root.emptyConversationTitle
        Layout.fillWidth:true;spacing:12
        Layout.maximumWidth: Design.ChatPreferences.textWidth
        Layout.alignment: Qt.AlignHCenter
        Design.InterfaceLabel {Layout.fillWidth:true;text:root.emptyConversationTitle;textFormat:Text.PlainText;wrapMode:Text.Wrap;color:Design.Theme.text;font.pixelSize:Design.Theme.pageTitleSize;font.weight:Font.Medium}
        Design.InterfaceLabel {visible:!!root.emptyConversationDescription;Layout.fillWidth:true;text:root.emptyConversationDescription;wrapMode:Text.Wrap;color:Design.Theme.secondary;font.pixelSize:Design.Theme.bodySize}
        Design.InterfaceLabel {visible:!!root.emptyConversationDescription;Layout.fillWidth:true;text:Design.UiText.get("先聊目标，不用先画流程");color:Design.Theme.secondary;font.pixelSize:Design.Theme.bodySize}
        // 引导只追加到当前草稿，保留原文，由用户检查并主动发送。
        Flow {
            visible: root.conversationStarters.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: childrenRect.height
            spacing: 8
            Repeater {
                model: root.conversationStarters
                delegate: Design.DialogAction {
                    required property var modelData
                    text: modelData.label
                    enabled: root.inputReady && root.controller.projects.writable && !root.controller.agent.busy
                    onClicked: root.appendDraftReference(modelData.prompt)
                }
            }
        }
    }
    // 恢复历史可能发生在后台授权刷新后，必须由用户确认才将临时文字追加到指定员工的草稿。
    Design.DialogAction {
        visible: root.teamSetupAvailable && start.hasInput && !!root.sessionId &&
                 root.sessionId === root.controller.currentSessionId
        enabled: root.inputReady && root.controller.projects.writable
        Layout.alignment: Qt.AlignHCenter
        Layout.maximumWidth: root.width
        text: Design.UiText.format("将临时草稿加入 %1 的输入框", [root.selectedContext?.employeeName || root.heading])
        onClicked: {
            const key = start.scope
            if (root.transferDraft(key, root.sessionId, true)) root.focusDraft(root.sessionId)
        }
    }
    // 只替换阅读区，切换配置不重建会话、输入框或覆盖未发送内容。
    Loader {
        Layout.fillWidth:true; Layout.fillHeight:true; Layout.minimumHeight:0
        // 详情、引导和输入框共用用户选择的阅读宽度，侧栏不参与正文排版。
        Layout.maximumWidth: Design.ChatPreferences.textWidth
        Layout.alignment: Qt.AlignHCenter
        active: !!root.conversationDetail && !!root.sessionId && !root.choosing
        visible: active
        sourceComponent: root.conversationDetail
        id: detailContent
        transform: Design.EntranceMotion { targetItem: detailContent; ready: detailContent.status === Loader.Ready }
    }
    Design.MessageReadingArea {
        id: messageBody
        // 与主会话保持一致，正文恢复期间不重复播放入场。
        visible: !root.conversationDetail && !!root.sessionId && !root.choosing
        Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumHeight:0
        links: transcript.documentLinks
        inputReady: root.inputReady
        onReferenceAdded: session => Qt.callLater(() => root.focusDraft(session))
        Design.WallpaperSurface { drawParticles: false; anchors.fill: parent; chat: true }
        Loader {
            anchors.fill:parent
            active:!!root.sessionId && root.controller.currentSessionId===root.sessionId && root.controller.messages.totalCount===0 && root.introduction!==null
            visible:active
            sourceComponent:root.introduction
        }
        Design.ChatScrollView {
        id: transcript
        // 嵌入页只装载自己的会话。临时隐藏仍保留同一会话的阅读位置，不重复创建其他员工的消息行。
        readonly property bool ownsSession: !!root.sessionId && root.controller.currentSessionId === root.sessionId
        model: ownsSession ? root.controller.messages : null
        reportFeed: root.reportFeed
        horizontalInset: 0
        speakerName: root.speakerName
        speakerPosition: root.speakerPosition
        clip:true
        anchors.fill:parent
        visible: ownsSession && (root.controller.messages.totalCount>0 || root.introduction===null)
        controller: root.controller
        onFileRequested: path => root.fileRequested(path)
        onImageRequested: image => root.imageRequested(image)
    }
    }
    Item { visible: !root.sessionId && !root.choosing && !root.teamSetupAvailable; Layout.fillHeight: true }
    Design.InterfaceLabel {
        visible: transcript.visible && !!root.readonlyDescription
        Layout.fillWidth: true
        Layout.maximumWidth: Design.ChatPreferences.textWidth
        Layout.alignment: Qt.AlignHCenter
        text: root.readonlyDescription
        color: Design.Theme.secondary
        font.pixelSize: Design.Theme.captionSize
        wrapMode: Text.Wrap
    }
    Loader {
        id: guide
        Layout.fillWidth: true
        Layout.maximumWidth: Design.ChatPreferences.textWidth
        Layout.alignment: Qt.AlignHCenter
        active: root.visible && !!root.planningGuide && root.setup && root.inputReady &&
                transcript.ownsSession && !!root.planner && root.planner.messages.totalCount > 0
        visible: active
        sourceComponent: root.planningGuide
    }
    Design.InterfaceLabel {
        visible: !guide.active && root.setup && !!root.sessionId && root.controller.currentSessionId === root.sessionId
        Layout.alignment: Qt.AlignHCenter
        text: root.setupHint
        font.pixelSize: Design.Theme.captionSize
        color: Design.Theme.secondary
    }
    Design.Composer {
        id: composer
        employeeName: root.inlineChooser && root.contexts.length > 1 ? (root.showPeople ? root.selectedContext?.employeeName : root.selectedContext?.label) || Design.UiText.get("切换员工") : ""
        employeeLabel: root.selectedContext?.label || ""
        onEmployeeRequested: root.chooseAgain()
        conversationHint: root.composerHint
        textSendButton:true
        Layout.fillWidth: true
        Layout.maximumWidth: Design.ChatPreferences.textWidth
        Layout.alignment: Qt.AlignHCenter
        visible: !!root.sessionId && root.controller.currentSessionId===root.sessionId
        controller: root.controller
        // 本地回显不经过 Agent 输入策略，员工会话不能降级为本地模拟回复。
        enabled:root.inputReady && (root.controller.agent.account!==0 || root.controller.agent.nativeAvailable)
        onSubmitted: {
            // 在策略页追问时回到原消息流，继续展示用户消息和模型回复。
            if (root.conversationDetail) root.detailSubmitted()
            transcript.revealLatest()
        }
        onApprovalRequested:root.approvalRequested()
    }
}
