pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat

WorkbenchDialog {
    id: root
    required property QtObject controller
    readonly property QtObject agent: controller.agent
    property var turns: []
    property var contextPreview: ({})
    title: Design.UiText.get("会话执行设置")
    modal: true
    anchors.centerIn: Overlay.overlay
    sizeClass: WorkbenchDialog.Compact
    standardButtons: Dialog.NoButton
    footer: WorkbenchDialogActions {
        primaryEnabled: !root.agent.authenticating && (mode.currentIndex < 3 || mode.currentIndex===5 || modelName.text.trim().length > 0) && (!attachHistory.visible || !attachHistory.checked || !!root.contextPreview.text)
        onPrimaryRequested: root.applySettings()
        onCancelled: root.reject()
    }
    onOpened: {
        turns = controller.transfer.turns(controller.currentSessionId)
        attachHistory.checked = false
        contextPreview = ({})
        mode.currentIndex = agent.account === 7 ? 5 : agent.account === 6 ? 4 : agent.account
        modelName.text = agent.model
        credentialPath.text = agent.credentialFile
        terminalAccess.checked = agent.apiTerminalPolicy === 1
        access.currentIndex = Math.min(mode.currentIndex>=3?1:2,agent.fullAccess ? 2 : agent.workspaceWrite ? 1 : 0)
        feedback.text = ""
    }
    function applySettings() {
        if(mode.currentIndex === 5 && root.agent.account !== 7) { feedback.text=Design.UiText.get("请先在账号与用量中选择 ACP 连接。");return }
        if(mode.currentIndex === 4 && root.agent.account !== 6) { feedback.text = Design.UiText.get("请先在账号与用量中选择第三方模型连接。"); return }
        if(mode.currentIndex === 3) {
            if(!agent.configureApi(modelName.text, credentialPath.text, access.currentIndex === 1, terminalAccess.checked ? 1 : 0)) return
        } else agent.configure(mode.currentIndex === 5 ? 7 : mode.currentIndex === 4 ? 6 : mode.currentIndex, modelName.text, access.currentIndex === 2 ? agent.workspaceWrite : access.currentIndex === 1, access.currentIndex === 2)
        if(mode.currentIndex===5 && (agent.account!==7 || agent.model!==modelName.text.trim() || agent.workspaceWrite!==(access.currentIndex===1) || agent.fullAccess)) {
            feedback.text=Design.UiText.get("ACP设置未保存，请核对运行状态与账号权限。");return
        }
        if (attachHistory.checked && mode.currentIndex > 0 && contextPreview.text)
            agent.includeHistory(first.currentIndex,last.currentIndex)
        else agent.includeHistory(-1,-1)
        accept()
    }
    onClosed: secret.clear()
    Connections {
        target: root.agent
        function onAccountUpdated(loggedIn: bool) { feedback.text = loggedIn ? Design.UiText.get("专用账号登录成功") : Design.UiText.get("专用账号已退出") }
        function onFailure(reason: string) { if (root.visible) feedback.text = reason }
    }
    contentItem: ScrollView {
        id: body
        clip: true
        contentWidth: availableWidth
        contentHeight: form.implicitHeight
        implicitHeight: Math.min(contentHeight, root.maximumBodyHeight)
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        ColumnLayout {
        id: form
        width: body.availableWidth
        spacing: 9
        Design.InterfaceLabel { text: Design.UiText.get("运行账号") }
        DialogSelect { id: mode; Layout.fillWidth: true; translateOptions: true; model: ["仅本地聊天", "本机 Codex 账号", "EX 专用 OpenAI API Key", "OpenAI API Agent", "当前第三方模型连接", "当前 ACP 连接"]; onActivated:access.currentIndex=Math.min(Math.max(0,access.currentIndex),currentIndex>=3?1:2) }
        RowLayout {
            visible: mode.currentIndex === 2
            DialogInput {
                id: secret; Layout.fillWidth: true; placeholderText: Design.UiText.get("专用 API Key")
                echoMode: TextInput.Password; selectByMouse: true
            }
            DialogAction {
                text: root.agent.authenticating ? Design.UiText.get("登录中") : Design.UiText.get("登录")
                enabled: secret.length > 0 && !root.agent.authenticating
                onClicked: { root.agent.login(secret.text); secret.clear() }
            }
        }
        DialogAction {
            visible: mode.currentIndex === 2; enabled: !root.agent.authenticating
            text: Design.UiText.get("退出 EX 专用账号"); onClicked: root.agent.logout()
        }
        DialogInput {
            id: credentialPath; visible: mode.currentIndex === 3; Layout.fillWidth: true
            Accessible.name: Design.UiText.get("API 凭据文件")
            placeholderText: Design.UiText.get("私有 env 文件绝对路径；留空使用启动环境")
        }
        Design.InterfaceLabel { visible: mode.currentIndex === 3; Layout.fillWidth: true; wrapMode: Text.Wrap
            color: Design.Theme.tokens.panelPlaceholderText; font.pixelSize: Design.Theme.captionSize
            text: Design.UiText.get("使用 Responses API；文件读写逐项审批，不提供终端执行。请填写模型 ID。")
        }
        Design.InterfaceLabel { id: feedback; visible: text.length > 0; Layout.fillWidth: true; wrapMode: Text.Wrap }
        Design.InterfaceLabel { visible: mode.currentIndex > 0; text: Design.UiText.get("模型"); Layout.topMargin: 4 }
        RowLayout {
            visible: mode.currentIndex > 0; Layout.fillWidth: true
            DialogInput {
                id: modelName; Layout.fillWidth: true
                Accessible.name: Design.UiText.get("模型 ID"); placeholderText: mode.currentIndex >= 3 ? Design.UiText.get("模型 ID") : Design.UiText.get("Codex 默认模型"); maximumLength: 128
            }
            DialogAction { visible: mode.currentIndex < 3; text: Design.UiText.get("查询模型"); onClicked: root.agent.listModels(mode.currentIndex) }
        }
        DialogSelect {
            visible: mode.currentIndex > 0 && mode.currentIndex < 3 && count > 0; Layout.fillWidth: true
            model: root.agent.models; displayText: Design.UiText.get("选择已查询的模型")
            onActivated: modelName.text = currentText
        }
        Design.DialogCheckBox { id: terminalAccess; visible:mode.currentIndex===3; Layout.fillWidth:true; text:Design.UiText.get("允许请求本机终端命令（每次审批）") }
        Design.InterfaceLabel { visible:mode.currentIndex===3 && terminalAccess.checked; Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get("终端以本机用户权限执行，不限于工作区；每条命令需单独批准。");color:Design.Theme.secondary }
        Design.InterfaceLabel { visible: mode.currentIndex > 0; text: Design.UiText.get("执行权限"); Layout.topMargin: 4 }
        DialogSelect {
            id: access; visible: mode.currentIndex > 0; Layout.fillWidth: true
            translateOptions: true; model: mode.currentIndex >= 3 ? ["只读", "工作区写入"] : ["只读", "工作区写入", "完全访问"]
        }
        Design.InterfaceLabel {
            visible: mode.currentIndex > 0; Layout.fillWidth: true; wrapMode: Text.Wrap
            color: Design.Theme.tokens.panelPlaceholderText; font.pixelSize: Design.Theme.captionSize
            text: mode.currentIndex === 5 ? Design.UiText.get("ACP工具逐次审批，只读模式须由Agent声明；不提供系统级沙箱。") : mode.currentIndex === 3 ? Design.UiText.get("文件工具每次都需审批；仅允许当前工作区，不支持命令执行。") : access.currentIndex === 2 ? Design.UiText.get("可访问文件和网络，执行时无需审批。")
                : access.currentIndex === 1 ? Design.UiText.get("允许修改当前工作区中的文件。") : Design.UiText.get("允许读取文件。")
        }
        Design.InterfaceLabel {
            visible: mode.currentIndex > 0; Layout.fillWidth: true; elide: Text.ElideMiddle
            color: Design.Theme.tokens.panelPlaceholderText; font.pixelSize: Design.Theme.captionSize; textFormat: Text.PlainText
            text: root.controller.workspacePath ? Design.UiText.get("工作区　") + root.controller.workspacePath
                : access.currentIndex > 0 ? Design.UiText.get("写入文件前，请先绑定工作区。") : Design.UiText.get("普通聊天 · 未绑定工作区")
        }
        Rectangle { visible: mode.currentIndex > 0; Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.tokens.panelMid; Layout.topMargin: 4 }
        Design.DialogCheckBox {
            id: attachHistory; padding: 0; spacing: 8

            visible: mode.currentIndex > 0 && root.turns.length > 0; text: Design.UiText.get("随下条消息发送所选历史")
        }
        RowLayout {
            visible: attachHistory.visible && attachHistory.checked
            DialogSelect { id: first; Layout.preferredWidth: 125; model: root.turns; onCurrentIndexChanged: root.contextPreview = ({}) }
            DialogSelect { id: last; Layout.preferredWidth: 125; model: root.turns; onCurrentIndexChanged: root.contextPreview = ({}) }
            DialogAction { text: Design.UiText.get("预览"); onClicked: root.contextPreview = root.agent.previewHistory(first.currentIndex,last.currentIndex) }
        }
        ScrollView {
            visible: attachHistory.visible && attachHistory.checked && !!(root.contextPreview.text || root.contextPreview.error)
            Layout.fillWidth: true; Layout.preferredHeight: 96
            TextArea {
                readOnly: true; wrapMode: TextEdit.Wrap; textFormat: TextEdit.PlainText
                text: root.contextPreview.error || ((root.contextPreview.names || []).join("、") + "\n" + (root.contextPreview.text || ""))
            }
        }
        Design.InterfaceLabel {
            visible: mode.currentIndex > 0; Layout.fillWidth: true; wrapMode: Text.Wrap
            color: Design.Theme.tokens.panelPlaceholderText; font.pixelSize: Design.Theme.captionSize
            text: Design.UiText.get("首次运行从新输入开始；续接线程时沿用已有上下文。")
        }
        }
    }
}
