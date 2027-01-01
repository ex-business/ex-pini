pragma ComponentBehavior: Bound
import QtQuick
import "WallpaperIntent.js" as Intent
import ExAgent.Chat
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 未选接收人前只编辑当前归属的临时草稿，不写当前打开的其他会话。
ColumnLayout {
    id: root
    required property string title
    required property string hint
    required property string action
    required property string scope
    property string note: Design.UiText.get("临时草稿仅在本窗口保留，暂未发送。")
    property bool compactEditor: false
    property bool sendMode: false
    property bool accessEnabled: false
    signal accessRequested()
    property bool namingEnabled: false
    property bool naming: false
    signal named(string name)
    // 首页未创建项目时也能配置背景，指令不作为项目描述传递。
    readonly property bool appearance: scope === "new-project" && /^\/(AI)?外观(?:\s|$)/.test(draft.trim())
    property var proposal: null
    property string advice: ""
    onDraftChanged: { proposal = null; advice = "" }
    onVisibleChanged: if (!visible) { naming = false; proposal = null; advice = "" }
    function previewAppearance() {
        if (draft.trim().startsWith("/AI外观")) {
            advice = "请在已配置模型的普通会话中使用 AI 外观"
            return
        }
        const input = draft.trim()
        proposal = Intent.local(/聊天|会话|首页/.test(input) ? input : input + " 首页")
        advice = proposal ? "" : "例如 /外观 聊天 极光 微光粒子 密度48 速度100 大小4 磨砂30 渐变"
    }
    onScopeChanged: naming = false
    // 归属和任职会话分开命名，打开接收人之前不关联任何模型会话。
    readonly property string imageOwner: scope ? "start:" + scope : ""
    readonly property bool hasImages: pictures.hasImages
    readonly property bool importing: pictures.busy || !!pictures.errorText
    readonly property bool hasInput: !!draft.trim() || hasImages
    readonly property int imageHeight: pictures.visible ? pictures.implicitHeight + 8 : 0
    property string guide: ""
    property bool writable: true
    property var drafts: ({})
    readonly property string draft: drafts[scope] || ""
    property bool chooserAvailable: false
    property bool chooserVisible: false
    readonly property alias chooserAnchor: recipientButton
    property Popup recipientMenu
    signal toggleChooser()
    signal requested()
    property var deliveryRuntime: null
    property string deliveryProject: ""
    signal deliveryOpened(string project, string requirement)
    readonly property bool canDeliver: !!deliveryRuntime && !!deliveryProject && !hasImages && !appearance && !naming
    readonly property bool planningEntry: canDeliver && !!draft.trim() && (deliveryProject === "inbox" || sendMode)
    function reviewDelivery() {
        if (!canDeliver || !draft.trim() || importing || !writable) return
        approval.source = scope
        approval.goal = draft.trim()
        approval.plan = deliveryRuntime.previewAutonomousProject(deliveryProject,approval.goal) || ({})
        approval.problem = approval.plan.error || (!approval.plan.token ? "未收到预览，请检查客户端连接。" : "")
        approval.open()
    }
    Popup {
        id: approval
        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(538,parent.width-32)
        height: Math.min(parent.height-36,body.implicitHeight+48)
        modal: true
        focus: true
        padding: 24
        closePolicy: busy ? Popup.NoAutoClose : Popup.CloseOnEscape | Popup.CloseOnPressOutside
        property var plan: ({})
        property string source: ""
        property string goal: ""
        property string problem: ""
        property bool busy: false
        background: Rectangle { radius: 18; color: Design.Theme.background; border.color: Design.Theme.border }
        enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Design.Theme.motionEnabled && Design.InteractionMotion.allowed ? 130 : 0 } }
        contentItem: ScrollView {
            contentWidth: availableWidth
            clip: true
            ColumnLayout {
                id: body
                width: approval.availableWidth
                spacing: 14
                Design.InterfaceLabel { text: "自主交付"; font.pixelSize: Design.Theme.pageTitleSize; font.weight: Font.DemiBold }
                Design.InterfaceLabel { Layout.fillWidth: true; textFormat: Text.PlainText; text: approval.goal; wrapMode: Text.Wrap }
                Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    visible: !!approval.plan.token
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    text: (approval.plan.create ? "新建项目和独立本地工作区" : "工作区  " + (approval.plan.path || "")) +
                          "\n" + (approval.plan.bound ? "沿用  " + approval.plan.team : approval.plan.resume ? "恢复原 5 人 Astra 团队，核对已完成步骤" : "新建  5 人 Astra 团队，按岗配置 5 项技能") +
                          "\n" + (approval.plan.flow ? "绑定流程  " + approval.plan.flow + "  v" + approval.plan.route.version : "发布并绑定本地流程  离线网页交付 v1")
                }
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    visible: !!approval.plan.token
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    text: "需求 → 独立评审 → 设计 → 复审 → 开发 → 验收 → 你签收"
                    font.weight: Font.DemiBold
                }
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    visible: !!approval.plan.token
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: Design.Theme.secondary
                    text: (approval.plan.bound ? "沿用以下会话权限与验收标准\n" + approval.plan.access + "\n\n" + approval.plan.criteria :
                          "系统账号运行。陆宸负责开发，可写入工作区，含 Git 暂存、提交、合并和推送能力。夏青策划、顾远评审、林音设计、何安验收，只读。\n" + approval.plan.criteria) +
                          "\n本批允许宿主保存交接副本并在离线浏览器取证，使用模型额度。不执行 Git 操作，不对外发布。"
                }
                Design.InterfaceLabel { Layout.fillWidth: true; visible: !!text; text: approval.problem; textFormat: Text.PlainText; wrapMode: Text.Wrap; color: Design.Theme.warning }
                RowLayout {
                    Layout.fillWidth: true
                    Item { Layout.fillWidth: true }
                    Design.DialogAction { text: "返回"; quiet: true; enabled: !approval.busy; onClicked: approval.close() }
                    Design.DialogAction {
                        primary: true
                        text: approval.busy ? "正在启动…" : approval.plan.resume ? "确认续接" : "确认并启动"
                        visible: !!approval.plan.token && !approval.problem
                        enabled: !approval.busy && approval.source === root.scope && approval.goal === root.draft.trim() && root.canDeliver
                        onClicked: {
                            approval.busy = true
                            const out = root.deliveryRuntime.confirmAutonomousProject(approval.plan.token) || ({})
                            approval.busy = false
                            if (!out.id || !out.requirement || !out.project) {
                                approval.problem = out.error || "未收到回执，请先核对项目运行记录，勿重复提交。"
                                return
                            }
                            approval.close()
                            if (root.scope === approval.source && root.draft.trim() === approval.goal) root.save(approval.source,"")
                            root.deliveryOpened(out.project,out.requirement)
                        }
                    }
                }
            }
        }
    }
    function focusEditor() { if (visible && writable) editor.forceActiveFocus() }
    function save(key, value) {
        if (!key || (drafts[key] || "") === value) return
        const next = Object.assign({}, drafts)
        if (value) next[key] = value
        else delete next[key]
        drafts = next
    }
    spacing: 16
    Item { visible: !!root.title; Layout.fillHeight: true; Layout.preferredHeight: 80 }
    RowLayout {
        Layout.fillWidth: true
        visible: !!root.title
        spacing: 12
        Image {
            visible: root.scope === "new-project" && !root.compactEditor && root.width >= 420
            source: visible ? Qt.resolvedUrl("../assets/glass-bot.svg") : ""
            sourceSize: Qt.size(264,192)
            Layout.preferredWidth: 96
            Layout.preferredHeight: 70
            fillMode: Image.PreserveAspectFit
        }
        Design.BrandMark {
            visible: root.scope !== "new-project" && !root.compactEditor && root.width >= 420
            navigationMark: true
            Layout.preferredWidth: 42
            Layout.preferredHeight: 42
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: root.title
            font.pixelSize: root.compactEditor ? Design.Theme.pageTitleSize : Design.Theme.displaySize
            font.weight: Font.DemiBold
            color: Design.Theme.text
            wrapMode: Text.Wrap
        }
    }
    Loader {
        Layout.fillWidth: true
        active: root.appearance && !!root.proposal
        visible: active
        sourceComponent: Design.WallpaperProposal {
            plan: root.proposal
            identity: root.scope + root.draft
            onFinished: applied => {
                root.proposal = null
                if (applied) root.save(root.scope,"")
                root.focusEditor()
            }
        }
    }
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: (root.compactEditor ? 96 : 128) + root.imageHeight
        radius: Design.Theme.composerRadius
        color: Design.Theme.editorGlass
        border.color: editor.activeFocus ? Design.Theme.accent : Design.Theme.editorEdge
        Behavior on border.color {
            enabled: Design.Theme.motionEnabled && Design.InteractionMotion.allowed
            ColorAnimation { duration: 140; easing.type: Easing.OutCubic }
        }
        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 12
            spacing: 8
            Design.ImageDraftStrip {
                id: pictures
                Layout.fillWidth: true
                owner: root.imageOwner
                accepting: root.writable && !root.appearance && !root.naming && !!root.imageOwner
                onAdded: root.focusEditor()
            }
            ScrollView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 0
                clip: true
                TextArea {
                    id: editor
                    // 切换归属时一并清空撤销历史，避免跨项目恢复另一份草稿。
                    property string loaded: ""
                    function reload() {
                        if (loaded === root.scope && text === root.draft) return
                        loaded = ""
                        clear()
                        text = root.draft
                        loaded = root.scope
                    }
                    Component.onCompleted: reload()
                    Connections {
                        target: root
                        function onScopeChanged() { editor.reload() }
                        function onDraftChanged() { editor.reload() }
                    }
                    onTextChanged: if (loaded && loaded === root.scope) root.save(loaded, text)
                    Keys.onShortcutOverride: event => {
                        if (pictures.accepting && event.matches(StandardKey.Paste) && ChatImageDrafts.canPaste)
                            event.accepted = true
                    }
                    Keys.onPressed: event => {
                        if (pictures.accepting && event.matches(StandardKey.Paste) && pictures.paste()) {
                            event.accepted = true
                            return
                        }
                        // 首页回车只预填项目名称和草稿，进入主会话后由用户发送。模板入口仍独立确认。
                        if (root.canDeliver && !root.sendMode && root.draft.trim() && root.writable && !root.importing &&
                            !inputMethodComposing && event.modifiers === Qt.NoModifier &&
                            (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                            event.accepted = true
                            if (!event.isAutoRepeat) root.planningEntry ? root.requested() : root.reviewDelivery()
                            return
                        }
                        if (root.importing || (!root.sendMode && !root.appearance) || !root.writable || inputMethodComposing ||
                            event.modifiers !== Qt.NoModifier ||
                            (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter)) return
                        event.accepted = true
                        if (!event.isAutoRepeat && root.hasInput) root.appearance ? root.previewAppearance() : root.requested()
                    }
                    readOnly: !root.writable
                    placeholderText: root.hint
                    Accessible.name: root.hint
                    background: null
                    wrapMode: TextEdit.Wrap
                    textFormat: TextEdit.PlainText
                    color: Design.Theme.text
                    placeholderTextColor: Design.Theme.secondary
                    font.pixelSize: Design.Theme.bodySize
                }
            }
            RowLayout {
                Layout.fillWidth: true
                Design.IconButton {
                    visible: !root.naming && !root.appearance
                    enabled: pictures.accepting && !root.importing
                    iconName: "image"
                    tooltip: Design.UiText.get("添加图片")
                    onClicked: pictures.choose()
                }
                Design.DialogAction {
                    id: recipientButton
                    visible: root.chooserAvailable && !root.naming
                    Accessible.expandable: true
                    Accessible.expanded: root.chooserVisible
                    quiet: true
                    text: Design.UiText.get("选择接收人")
                    onClicked: root.toggleChooser()
                }
                Design.DialogInput {
                    id: nameInput
                    visible: root.naming
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    placeholderText: Design.UiText.get("团队名称")
                    Accessible.name: placeholderText
                    Keys.onEscapePressed: root.naming = false
                }
                Design.DialogAction {
                    visible: root.naming
                    text: Design.UiText.get("取消")
                    quiet: true
                    onClicked: root.naming = false
                }
                Design.DialogAction {
                    visible: !root.naming && !!root.guide && !root.draft && root.writable
                    text: Design.UiText.get("引导我配置")
                    Layout.maximumWidth: root.width * 0.36
                    quiet: true
                    onClicked: {
                        root.save(root.scope, root.guide)
                        editor.forceActiveFocus()
                        editor.cursorPosition = editor.length
                    }
                }
                Design.DialogAction {
                    visible: root.accessEnabled && !root.naming
                    enabled: root.writable
                    quiet: true
                    text: Design.UiText.get("只读") + " ▾"
                    Accessible.name: Design.UiText.get("执行权限")
                    onClicked: root.accessRequested()
                }
                Design.InterfaceLabel {
                    visible: !root.naming && (!root.guide || !!root.draft || !root.writable)
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: root.deliveryProject === "inbox" && root.draft.trim() && !root.advice && !root.hasImages
                          ? "创建项目后确认发送，AI 将推荐经理、团队和流程。"
                          : root.advice ? Design.UiText.get(root.advice) : root.note
                    color: Design.Theme.secondary
                    font.pixelSize: Design.Theme.captionSize
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
                Item { Layout.fillWidth: true; visible: !root.naming && !!root.guide && !root.draft && root.writable }
                Design.DialogAction {
                    visible: root.canDeliver && !!root.draft.trim()
                    // 首页快速入口使用固定方案，经理选项在项目会话的 AI 编排卡中确认。
                    text: root.planningEntry ? "按模板交付" : "自主交付"
                    primary: !root.planningEntry
                    enabled: root.writable && !root.importing
                    onClicked: root.reviewDelivery()
                }
                Design.DialogAction {
                    visible: !!root.action
                    primary: root.planningEntry || !root.canDeliver || !root.draft.trim()
                    enabled: root.writable && !root.importing && (!root.sendMode || root.hasInput) && (!root.naming || !!nameInput.text.trim())
                    Layout.maximumWidth: Math.max(90,root.width * 0.48)
                    text: root.appearance ? Design.UiText.get("本机外观预览") : root.naming ? Design.UiText.get("确认创建") : root.planningEntry ? (root.sendMode ? "发送并编排" : "新建并编排") : root.action
                    onClicked: {
                        if (root.appearance) root.previewAppearance()
                        else if (!root.namingEnabled) root.requested()
                        else if (root.naming) root.named(nameInput.text.trim())
                        else {
                            nameInput.clear()
                            root.naming = true
                            nameInput.forceActiveFocus()
                        }
                    }
                }
            }
        }
    }
    Item { visible: !!root.title; Layout.fillHeight: true; Layout.preferredHeight: 180 }
}
