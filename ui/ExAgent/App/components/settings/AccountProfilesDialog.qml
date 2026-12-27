pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

WorkbenchDialog {
    id: root
    required property QtObject controller
    readonly property QtObject agent: controller.agent
    readonly property var profiles: agent.accounts
    property string selectedId: ""
    property string feedback: ""
    readonly property var selected: {
        const rows = profiles.rows
        for (let i = 0; i < rows.length; ++i) if (rows[i].id === selectedId) return rows[i]
        return ({})
    }
    function label(id: string): string {
        const rows = profiles.rows
        for (let i=0; i<rows.length; ++i) if(rows[i].id===id) return rows[i].name
        return id
    }
    function limitText(limits): string {
        if(!limits) return ""
        const parts=[]
        for(const key of ["primary","secondary"]) {
            const w=limits[key]
            if(!w || w.usedPercent === undefined) continue
            parts.push(Design.UiText.get(key === "primary" ? "主窗口" : "次窗口") + " " + w.usedPercent + "%" + (w.resetsAt ? " · " + new Date(w.resetsAt*1000).toISOString() : ""))
        }
        return parts.join("\n")
    }
    function status(value: int): string { return Design.UiText.get(["未核验", "可用", "已达限额", "已停用", "需要登录"][value] || "未知") }
    title: "账号与用量"
    modal: true
    anchors.centerIn: Overlay.overlay
    sizeClass: WorkbenchDialog.Wide
    onOpened: { accountSearch.clear(); selectedId = agent.selectedProfile; nextModel.text = agent.model; automatic.checked = agent.autoAccountSwitch; feedback = "" }
    Connections { target: root.profiles; function onFailure(reason: string) { if(root.visible) root.feedback=reason } }
    Connections { target: root.agent; function onFailure(reason: string) { if(root.visible) root.feedback=reason } }
    footer: WorkbenchDialogActions {
        primaryText: "从下一轮使用"
        primaryEnabled: root.profiles.writable && !!root.selected.id && root.selected.enabled === 1 && ((root.selected.kind !== 3 && root.selected.kind !== 6) || nextModel.text.trim().length > 0)
        onPrimaryRequested: {
            if(root.agent.useProfile(root.selectedId,nextModel.text,automatic.checked))root.close()
            else if(!root.feedback)root.feedback=Design.UiText.get("当前不能切换账号。")
        }
        onCancelled: root.close()
    }
    contentItem: ScrollView {
        id: body
        clip: true
        contentWidth: availableWidth
        implicitHeight: Math.min(form.implicitHeight, root.maximumBodyHeight)
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        ColumnLayout {
            id: form; width: body.availableWidth; spacing: 12
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                text: root.agent.busy ? Design.UiText.get("当前运行仍使用：") + root.label(root.agent.runningProfile) + "\n" + Design.UiText.get("切换仅从下一轮生效，不会中断或重放当前任务。") : Design.UiText.get("选择下一轮使用的账号与模型。")
            }
            Label { visible: !!root.feedback || !!root.profiles.error; text: root.feedback || root.profiles.error; Layout.fillWidth: true; wrapMode: Text.Wrap; color: root.warningBorder }
            DialogInput { id: accountSearch; Layout.fillWidth: true; placeholderText: Design.UiText.get("搜索账号"); Accessible.name: Design.UiText.get("搜索账号") }
            ListView {
                id: accountList
                Layout.fillWidth: true; Layout.preferredHeight: Math.min(count*78,312)
                clip: true; spacing: 12; reuseItems: true; cacheBuffer: 156
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar {}
                model: root.visible ? root.profiles.rows.filter(function(item) { return (item.name || "").toLowerCase().indexOf(accountSearch.text.trim().toLowerCase()) >= 0 }) : []
                delegate: AbstractButton {
                    id: row
                    required property var modelData
                    width: accountList.width; implicitHeight: 66
                    onClicked: { root.selectedId=modelData.id; nextModel.text=modelData.model || (modelData.kind===7?"":root.agent.model); if(modelData.kind===7)automatic.checked=false; root.feedback="" }
                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                    background: Rectangle { radius: Design.Theme.controlRadius; color: root.selectedId === row.modelData.id ? root.palette.button : row.hovered ? root.palette.base : "transparent"; border.color: root.selectedId === row.modelData.id ? root.palette.highlight : root.palette.mid }
                    contentItem: Column {
                        leftPadding: 12; rightPadding: 12; topPadding: 8; spacing: 5
                        Text { text: row.modelData.name + " · " + root.status(row.modelData.status); color: root.palette.text; font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium; textFormat: Text.PlainText }
                        Text { width: parent.width-24; elide: Text.ElideRight; color: Design.Theme.tokens.panelPlaceholderText; font.pixelSize: Design.Theme.compactSize; textFormat: Text.PlainText
                            text: (row.modelData.plan || Design.UiText.get("套餐未知")) + " · " + Design.UiText.get("已上报 Token：") + row.modelData.tokens + " · " + Design.UiText.get("已上报运行：") + row.modelData.knownRuns }
                    }
                    Accessible.name: modelData.name + "，" + root.status(modelData.status)
                }
            }
            RowLayout {
                DialogAction { text: Design.UiText.get("添加账号…"); enabled: root.profiles.writable; onClicked: create.open() }
                DialogAction { text: root.selected.enabled === 1 ? Design.UiText.get("停用") : Design.UiText.get("启用"); enabled: !!root.selected.id && root.profiles.writable; onClicked: root.profiles.setEnabled(root.selectedId,root.selected.enabled !== 1) }
                DialogAction { text: Design.UiText.get("下次手动核验"); enabled: !!root.selected.id && root.profiles.writable; onClicked: root.profiles.resetAvailability(root.selectedId) }
                DialogAction { visible: !!root.selected.home; text: Design.UiText.get("登录所选账号"); enabled: root.controller.projects.writable && root.profiles.writable && root.selected.enabled === 1 && !root.agent.authenticating; onClicked: root.agent.loginProfile(root.selectedId) }
            }
            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; color: Design.Theme.tokens.panelPlaceholderText
                text: (root.selected.owner || "") + (root.selected.scope ? "\n"+Design.UiText.get("计费范围：")+root.selected.scope : "") + (root.selected.limits ? "\n"+root.limitText(root.selected.limits) : "") }
            Label { text: Design.UiText.get("下一轮模型") }
            DialogInput { id: nextModel; Layout.fillWidth: true; maximumLength: 128; placeholderText: root.selected.kind === 7 ? Design.UiText.get("留空使用 Agent 默认模型") : root.selected.kind === 3 || root.selected.kind === 6 ? Design.UiText.get("模型 ID") : Design.UiText.get("Codex 默认模型") }
            Label { visible: root.selected.kind === 7; Layout.fillWidth:true;wrapMode:Text.Wrap;color:Design.Theme.secondary;text:root.selected.acp ? root.selected.acp.program : "";textFormat:Text.PlainText }
            Label { visible: root.selected.kind === 6; Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.secondary; text: root.selected.gateway ? root.selected.gateway.baseUrl : ""; textFormat: Text.PlainText }
            Design.DialogCheckBox {
                id: automatic; enabled:root.selected.kind!==7; text: Design.UiText.get("新一轮遇限额时自动选择已验证的候选账号"); Layout.fillWidth: true

            }
            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.tokens.panelPlaceholderText; font.pixelSize: Design.Theme.captionSize
                text: Design.UiText.get("只选择同引擎、模型相容且已验证的账号；不重试已发送的消息。Token 为已收到的运行快照，不代表账单金额；未知套餐和缺失用量不会估算。") }
            Label { visible: root.profiles.coverage === 2; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("统计容量已满：这里只显示已保留的上报记录，完整快照仍保存在对应聊天。") }
            Label { visible: !root.profiles.usageReady && !root.profiles.error; text: Design.UiText.get("正在加载用量记录…") }
        }
    }
    WorkbenchDialog {
        id: create
        title: "添加账号"; modal: true; anchors.centerIn: Overlay.overlay; sizeClass: WorkbenchDialog.Compact
        onOpened: { acpForm.reset(); name.clear(); credential.clear(); model.clear(); scope.clear(); root.feedback=""; gatewayImages.checked=false; gatewayTools.checked=false }
        footer: WorkbenchDialogActions {
            primaryText: "添加"; primaryEnabled: !!name.text.trim() && (kind.currentIndex === 5 ? acpForm.hasProgram : kind.currentIndex < 2 || (!!model.text.trim() && !!credential.text.trim() && !!gatewayAddress.text.trim()))
            onPrimaryRequested: {
                let id=""
                if(kind.currentIndex===5) { const connection=acpForm.value(); if(!connection)return; id=root.profiles.createAcp(name.text,model.text,connection) }
                else id=kind.currentIndex < 2 ? root.profiles.create(kind.currentIndex===0?1:3,name.text,credential.text,model.text,scope.text) : root.profiles.createGateway(name.text,credential.text,model.text,{version:1,protocol:1,provider:kind.currentIndex===2?"google":kind.currentIndex===3?"xai":"custom",baseUrl:gatewayAddress.text,development:0,images:gatewayImages.checked?1:0,tools:gatewayTools.checked?1:0})
                if(id){root.selectedId=id;nextModel.text=model.text;create.close()}
            }
            onCancelled: create.close()
        }
        contentItem: ScrollView {
            id: createBody
            clip: true; contentWidth: availableWidth
            implicitHeight: Math.min(createForm.implicitHeight,create.maximumBodyHeight)
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ColumnLayout {
            id: createForm; width: createBody.availableWidth
            spacing: 10
            DialogSelect { id: kind; Layout.fillWidth: true; translateOptions: true; model: ["独立 Codex 登录", "OpenAI API 凭据引用", "Google Gemini", "xAI Grok", "自定义兼容 API", "ACP 原生 Agent"]
                onActivated: { gatewayAddress.text=currentIndex===2?"https://generativelanguage.googleapis.com/v1beta/openai/":currentIndex===3?"https://api.x.ai/v1/":""; credential.clear(); gatewayImages.checked=false; gatewayTools.checked=false }
            }
            DialogInput { id: name; Layout.fillWidth: true; placeholderText: Design.UiText.get("账号名称"); maximumLength: 80 }
            DialogInput { id: gatewayAddress; visible: kind.currentIndex>=2 && kind.currentIndex<5; Layout.fillWidth: true; maximumLength: 2048; placeholderText: Design.UiText.get("兼容 API 基础地址（HTTPS）") }
            DialogInput { id: credential; visible: kind.currentIndex>=1 && kind.currentIndex<5; Layout.fillWidth: true; maximumLength:4096; placeholderText: kind.currentIndex>=2 ? Design.UiText.get("包含 MODEL_API_KEY 的私有 env 文件绝对路径") : Design.UiText.get("私有 env 文件绝对路径；留空使用启动环境") }
            Design.AcpConnectionForm { id:acpForm; visible:kind.currentIndex===5; Layout.fillWidth:true }
            DialogInput { id: model; Layout.fillWidth: true; placeholderText: Design.UiText.get("默认模型（可在使用时修改）"); maximumLength: 128 }
            DialogInput { id: scope; visible:kind.currentIndex<2; Layout.fillWidth: true; placeholderText: Design.UiText.get("计费范围标识（可选，同范围不互相切换）"); maximumLength: 200 }
            Design.DialogCheckBox { id: gatewayImages; visible:kind.currentIndex>=2 && kind.currentIndex<5; Layout.fillWidth:true; text:Design.UiText.get("启用兼容图片输入（模型须支持）") }
            Design.DialogCheckBox { id: gatewayTools; visible:kind.currentIndex>=2 && kind.currentIndex<5; Layout.fillWidth:true; text:Design.UiText.get("启用工作区文件工具（每次审批）") }
            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; color: Design.Theme.tokens.panelPlaceholderText; visible:kind.currentIndex!==5; text: kind.currentIndex===0 ? Design.UiText.get("使用独立私有登录目录，创建后点击登录所选账号。") : Design.UiText.get("这里只保存文件路径，不保存密钥；新账号先手动发送一次完成核验。") }
            Label { visible: !!root.feedback; text: root.feedback; Layout.fillWidth: true; wrapMode: Text.Wrap }
            }
        }
    }
}
