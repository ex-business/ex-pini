pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtCore as Core
import ExAgent.App as Design
import ExAgent.Chat

Window {
    id: root
    readonly property var sleepingWorkspaces: consoleModel.sleepingWorkspaces
    readonly property var navigationTabs: consoleModel.tabHeaders
    readonly property var activityRows: consoleModel.terminalActivity
    function launchRemote(spec) {
        const error=consoleModel.launchAgent(spec.name,"",spec.program,spec.arguments,"")
        if(error)return error
        showConsole();interactive.checked=true
        return ""
    }
    function openActivityTab(id: string) {
        const i = consoleModel.tabHeaders.findIndex(tab => tab.id === id)
        if (i < 0) return
        selectTab(i)
        if (floating.visible && floatingId === id) { floating.raise(); floating.requestActivate(); return }
        showConsole()
        if (consoleModel.ownsInput && primaryPane.supported) {
            interactive.checked = true
            Qt.callLater(() => primaryPane.focusTerminal())
        }
    }
    required property string workspace
    signal returnRequested(string conversation)
    required property AgentController agent
    title: Design.UiText.get("工作区终端")
    color: Design.Theme.terminalTokens.background
    width: 960; height: 630
    minimumWidth: 610; minimumHeight: 390
    property bool historyOpen: false
    readonly property alias historyBackend: consoleModel
    function showAgentLauncher() { showConsole(); launcher.open() }
    function continueChat() {
        // 仍由原终端续接后端持有输入租约；忙碌回合不能接管。
        const binding = agent.terminalBinding(workspace)
        if (agent.busy || (!binding.threadId && !binding.source)) return
        consoleModel.continueCodex(binding)
        showConsole()
    }
    SessionConsole { id: consoleModel; onConversationReady: binding => root.agent.syncTerminalConversation(binding) }
    AgentLauncher { id: launcher; backend: consoleModel; workspace: root.workspace }
    readonly property string selectedId: consoleModel.current.id || ""
    // 后端丢失时只展示历史，不把新 Shell 误称为原进程恢复。
    readonly property bool historicalSnapshot: consoleModel.selected >= 0 && consoleModel.current.state === SessionConsole.Ended
    property string pinnedId: ""
    property string floatingId: ""
    function selectTab(index) {
        const id = consoleModel.tabHeaders[index].id
        if (id === pinnedId) pinnedId = selectedId
        consoleModel.select(index)
    }
    function splitTerminal() {
        const original = selectedId
        consoleModel.shell(consoleModel.current.cwd || root.workspace)
        if (selectedId !== original) {
            pinnedId = original
            interactive.checked = true
            Qt.callLater(() => primaryPane.focusTerminal())
        }
    }
    Window {
        id: floating
        title: "浮动终端 · " + root.floatingId.slice(-8)
        width: 720; height: 440; minimumWidth: 260; minimumHeight: 160
        onClosing: root.floatingId = ""
        TerminalPane {
            anchors.fill: parent
            visible: floating.visible
            backend: consoleModel
            terminalId: root.floatingId
            caption: "关闭窗口可返回终端页签"
        }
    }
    Core.Settings {
        id: prefs
        category: "SessionConsoleWindow"
        property real historyWidth: 210
        property bool reopen: false
        property bool focusInput: true
    }
    function showConsole() {
        show()
        raise()
        requestActivate()
    }
    function restoreWindow() { if (prefs.reopen) show() }
    function saveLayout() {
        if (visible && leftPane.width > 0) prefs.historyWidth = leftPane.width
        prefs.focusInput = input.activeFocus
        prefs.reopen = visible
        prefs.sync()
    }
    onClosing: { saveLayout(); prefs.reopen = false; prefs.sync() }
    onVisibleChanged: {
        consoleModel.setConsoleVisible(visible)
        if (!visible) { floating.close(); return }
        prefs.reopen = true
        consoleModel.poll()
        Qt.callLater(() => {
            leftPane.SplitView.preferredWidth = prefs.historyWidth
            if (prefs.focusInput) input.forceActiveFocus()
            else output.forceActiveFocus()
        })
    }
    Timer { interval: 700; running: root.visible; repeat: true; onTriggered: consoleModel.poll(!primaryPane.visible) }
    SplitView {
        id: split
        anchors.fill: parent
        anchors.margins: 14
        handle: Rectangle { implicitWidth: 12; color: "transparent"; Rectangle { anchors.centerIn: parent; width: 1; height: parent.height; color: Design.Theme.terminalTokens.border } }
        ColumnLayout {
            id: leftPane
            visible: root.historyOpen
            SplitView.preferredWidth: prefs.historyWidth
            SplitView.minimumWidth: 150
            spacing: 7
            Label { text: Design.UiText.get("终端管理"); font.pixelSize: 16; font.bold: true; color: Design.Theme.terminalTokens.text }
            TerminalAction { darkChrome: true; glyph: "clock"; checkable: true;
                text: "后台 Pi 自动休眠"
                checked: consoleModel.hibernationEnabled
                onToggled: consoleModel.configureHibernation(checked,consoleModel.idleMinutes)
            }
            RowLayout {
                visible: consoleModel.hibernationEnabled
                Label { text: "空闲分钟"; color: Design.Theme.terminalTokens.secondary }
                SpinBox {
                    palette.text: Design.Theme.terminalTokens.text
                    palette.buttonText: Design.Theme.terminalTokens.text
                    palette.base: Design.Theme.terminalTokens.panelBase
                    palette.button: Design.Theme.terminalTokens.panelButton
                    palette.mid: Design.Theme.terminalTokens.panelMid
                    background: Rectangle { radius: Design.Theme.controlRadius; color: Design.Theme.terminalTokens.panelBase; border.color: Design.Theme.terminalTokens.panelMid }
                    from: 1; to: 1440; editable: true; value: consoleModel.idleMinutes
                    onValueModified: consoleModel.configureHibernation(true,value)
                }
            }
        }
        ColumnLayout {
            SplitView.fillWidth: true
            spacing: 8
            RowLayout {
                Layout.fillWidth: true
                TerminalAction { darkChrome: true; glyph: "sidebar"; text: Design.UiText.get("终端管理"); checked: root.historyOpen; onClicked: root.historyOpen = !root.historyOpen }
                Rectangle { implicitWidth: 1; implicitHeight: 16; color: Design.Theme.terminalTokens.border }
                Label { text: "终端"; font.bold: true; font.pixelSize: 18; color: Design.Theme.terminalTokens.text; Layout.fillWidth: true }
                TerminalAction { darkChrome: true; glyph: "plus"; primary: true; text: Design.UiText.get("新终端"); onClicked: consoleModel.shell(root.workspace) }
            }
            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.terminalTokens.border }
            RowLayout {
                Layout.fillWidth: true
                spacing: 4
            ListView {
                id: tabs
                Layout.fillWidth: true; Layout.preferredHeight: 30
                orientation: ListView.Horizontal; spacing: 2; clip: true
                model: consoleModel.tabHeaders
                currentIndex: consoleModel.selected
                onCurrentIndexChanged: if (currentIndex >= 0) positionViewAtIndex(currentIndex,ListView.Contain)
                delegate: TerminalAction { darkChrome: true;
                    glyph: "terminal"
                    required property int index
                    required property var modelData
                    height: tabs.height
                    text: modelData.title + " · " + (index + 1)
                    checked: index === consoleModel.selected
                    onClicked: root.selectTab(index)
                }
            }
                TerminalAction { darkChrome: true; glyph: "chat"; visible: enabled
                    text: "续接当前聊天"
                    enabled: { const active = root.agent.busy; const account = root.agent.account; const binding=root.agent.terminalBinding(root.workspace); return !active && (!!binding.threadId || !!binding.source) }
                    onClicked: root.continueChat()
                    ToolTip.visible: hovered
                    ToolTip.text: Design.UiText.get(root.agent.terminalAgent && !root.agent.nativeAvailable ? "查看同步历史，回复请在对应终端输入" : "终端已结束回合会同步，退出后可回原生聊天发送")
                }
                TerminalAction { darkChrome: true; glyph: "refresh"
                    visible: !!consoleModel.current.conversationBinding
                    enabled: consoleModel.current.state === SessionConsole.Ended && !root.agent.terminalSyncing
                    text: Design.UiText.get(root.agent.terminalSyncing ? "正在同步聊天" : "同步聊天")
                    onClicked: root.agent.syncTerminalConversation(consoleModel.current.conversationBinding)
                }
                TerminalAction { darkChrome: true; glyph: "back"
                    visible: !!consoleModel.current.conversationId
                    enabled: consoleModel.current.state === SessionConsole.Ended
                    text: Design.UiText.get(root.agent.terminalAgent && !root.agent.nativeAvailable ? "查看聊天历史" : "返回原生聊天")
                    onClicked: { root.agent.syncTerminalConversation(consoleModel.current.conversationBinding || ({})); root.returnRequested(consoleModel.current.conversationId) }
                    ToolTip.visible: hovered
                    ToolTip.text: Design.UiText.get(root.agent.terminalAgent && !root.agent.nativeAvailable ? "返回同步历史，继续回复请使用对应终端" : "在终端输入 /exit 退出后返回")
                }
                TerminalAction { darkChrome: true; glyph: "terminal"; checkable: true;
                    id: interactive
                    visible: primaryPane.supported && consoleModel.ownsInput
                    enabled: consoleModel.current.state === 1
                    text: checked ? "交互" : "记录"
                    onToggled: if (checked) Qt.callLater(() => primaryPane.focusTerminal())
                }
                TerminalAction { darkChrome: true; glyph: "sidebar"
                    text: root.pinnedId ? "合并视图" : "分屏"
                    visible: interactive.visible
                    enabled: root.pinnedId || (interactive.enabled && root.selectedId !== root.floatingId)
                    onClicked: { if (root.pinnedId) root.pinnedId = ""; else root.splitTerminal() }
                }
                TerminalAction { darkChrome: true; glyph: "expand"
                    text: root.floatingId ? "收回终端" : "浮动"
                    visible: interactive.visible
                    enabled: !!root.floatingId || interactive.enabled
                    onClicked: {
                        if (root.floatingId) { floating.close(); return }
                        interactive.checked = true
                        root.floatingId = root.selectedId
                        floating.show(); floating.raise(); floating.requestActivate()
                    }
                }
                TerminalAction { darkChrome: true; glyph: "search"; text: "搜索回滚"; visible: !primaryPane.visible; enabled: !!root.selectedId; onClicked: savedHistory.open() }
            }
            TerminalHistoryDialog { id: savedHistory; backend: consoleModel; terminalId: root.selectedId; parent: Overlay.overlay }
            SplitView {
                Layout.fillWidth: true; Layout.fillHeight: true
                handle: Rectangle { implicitWidth: 8; color: "transparent" }
                id: paneSplit
                visible: root.visible && interactive.checked && interactive.visible && ((interactive.enabled && root.selectedId !== root.floatingId) || (!!root.pinnedId && root.pinnedId !== root.floatingId))
                TerminalPane {
                    id: primaryPane
                    SplitView.fillWidth: true; SplitView.minimumWidth: 120
                    visible: parent && root.visible && interactive.checked && interactive.visible && interactive.enabled && root.selectedId !== root.floatingId
                    terminalId: root.selectedId; backend: consoleModel; caption: consoleModel.current.title || ""
                }
                TerminalPane {
                    SplitView.preferredWidth: Math.max(150, paneSplit.width * 0.48); SplitView.minimumWidth: 120
                    visible: !!root.pinnedId && root.pinnedId !== root.selectedId && root.pinnedId !== root.floatingId
                    terminalId: root.pinnedId; backend: consoleModel; caption: { const i = consoleModel.tabHeaders.findIndex(tab => tab.id === root.pinnedId); return i < 0 ? "" : consoleModel.tabHeaders[i].title + " · " + (i + 1) }
                }
            }
            RowLayout {
                visible: root.historicalSnapshot
                Layout.fillWidth: true
                Label {
                    Layout.fillWidth: true
                    text: Design.UiText.get("历史快照 · 原终端进程已不可用，内容仅供查看和复制。")
                    color: Design.Theme.terminalTokens.secondary
                    wrapMode: Text.Wrap
                }
                TerminalAction {
                    darkChrome: true; glyph: "plus"; text: Design.UiText.get("在原目录新建终端")
                    onClicked: consoleModel.shell(consoleModel.current.cwd || root.workspace)
                }
            }
            ScrollView {
                visible: !paneSplit.visible
                Layout.fillWidth: true; Layout.fillHeight: true
                TextArea {
                    id: output
                    color: Design.Theme.terminalTokens.text; padding: 12; background: Rectangle { radius: Design.Theme.controlRadius; color: Design.Theme.terminalTokens.code }
                    text: consoleModel.current.text || ""
                    readOnly: true; selectByMouse: true; textFormat: TextEdit.PlainText
                    // 快照沿用终端字体回退；保留原始行，不再次软换行。
                    font.family: { const installed = Qt.fontFamilies(); return ["MesloLGS NF", "FiraCode Nerd Font Mono", "Menlo"].find(name => installed.includes(name)) || "monospace" }
                    font.pixelSize: 12; wrapMode: TextEdit.NoWrap
                    onTextChanged: cursorPosition = length
                }
            }
            Label {
                Layout.fillWidth: true; elide: Text.ElideMiddle; color: Design.Theme.terminalTokens.secondary; font.pixelSize: 11
                text: consoleModel.selected < 0 ? Design.UiText.get("新建工作区终端，或从聊天菜单选择“在终端继续”")
                    : (consoleModel.current.state === 1 ? "运行中 · PID " + consoleModel.current.pid
                    : consoleModel.current.state === SessionConsole.Sleeping ? "已休眠 · 已保存画面"
                    : consoleModel.current.state === SessionConsole.Ended ? "历史快照 · 后端不可用" : "正在核对后端") + "　" + consoleModel.current.cwd
            }
            Label { visible: !!text; text: consoleModel.error; Layout.fillWidth: true; wrapMode: Text.Wrap }
            TextField {
                id: input
                color: Design.Theme.terminalTokens.text; placeholderTextColor: Design.Theme.terminalTokens.muted
                background: Rectangle { radius: Design.Theme.controlRadius; color: Design.Theme.terminalTokens.surface; border.color: input.activeFocus ? Design.Theme.terminalTokens.panelHighlight : Design.Theme.terminalTokens.border }
                visible: !paneSplit.visible
                readonly property string terminalId: consoleModel.current.id || ""
                onTerminalIdChanged: text = consoleModel.draft(terminalId)
                onTextEdited: consoleModel.setDraft(terminalId, text)
                Layout.fillWidth: true; enabled: consoleModel.current.state === 1 && root.selectedId !== root.floatingId
                placeholderText: root.historicalSnapshot ? "历史快照无法输入，请在原目录新建终端"
                    : consoleModel.current.state === SessionConsole.Sleeping ? "终端已休眠，请先唤醒后输入"
                    : consoleModel.current.state !== 1 ? "终端尚未就绪，暂时无法输入" : "输入命令或消息，按回车发送"
                Keys.onPressed: event => {
                    if (text.length === 0 && [Qt.Key_Up, Qt.Key_Down, Qt.Key_Escape].includes(event.key)) {
                        consoleModel.sendNavigationKey(event.key)
                        event.accepted = true
                    }
                }
                onAccepted: {
                    if (text.length === 0) consoleModel.sendNavigationKey(Qt.Key_Return)
                    else { consoleModel.send(text); consoleModel.setDraft(terminalId, ""); clear() }
                }
            }
        }
    }
}
