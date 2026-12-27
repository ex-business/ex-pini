pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

Design.WorkbenchDialog {
    id: dialog
    required property QtObject controller
    property var source: ({})
    property var choices: []
    property bool extracted: false
    property string failure: ""
    readonly property var selected: choices[receiver.currentIndex] || ({})
    readonly property var keys: ["goal","constraints","versions","conclusions","gaps"]
    readonly property var captions: ["目标","约束","文件版本","结论","遗漏项"]
    title: Design.UiText.get("模型接力")
    modal: true
    anchors.centerIn: Overlay.overlay
    preferredHeight: 592
    width: Math.min(560, Overlay.overlay ? Overlay.overlay.width-32 : 560)
    function field(i: int): var { return fields.itemAt(i) }
    function extract() {
        const result = controller.relayModel(Object.assign({},source,{extract:true}),false)
        if (result.error) { failure = result.error; return }
        let added = false
        for (let i=0;i<keys.length;i++) {
            const value = result.fields[keys[i]]
            if (!field(i).value && value) { field(i).value = value; added = true }
        }
        if (added) extracted = true
        failure = added ? "" : "没有可填入空栏的正文"
    }
    function begin() {
        extracted = false
        source = controller.relayContext()
        if (!source.session) return
        failure = ""
        choices = controller.agent.accounts.rows.filter(p => p.enabled === 1)
        const other = choices.findIndex(p => p.id !== controller.agent.selectedProfile)
        receiver.currentIndex = other >= 0 ? other : choices.length ? 0 : -1
        modelId.text = selected.model || ""
        for (let i=0;i<fields.count;i++) field(i).value = ""
        open()
    }
    Connections {
        target: dialog.controller
        function onSessionChanged() {
            if (dialog.visible && dialog.source.session !== dialog.controller.currentSessionId)
                dialog.close()
        }
    }
    function createDraft() {
        const values = {}
        for(let i=0;i<fields.count;i++) values[keys[i]]=field(i).value
        const result = controller.relayModel(Object.assign({},source,{
            profile:selected.id,model:modelId.text,fields:values
        }),true)
        if (result.error) { failure = result.error; return }
        close()
    }
    contentItem: ColumnLayout {
        spacing: 12
        RowLayout {
            Layout.fillWidth: true
            Design.InterfaceLabel {
                Layout.fillWidth: true; Layout.minimumWidth: 0; wrapMode: Text.Wrap
                font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
                text: Design.UiText.get("只读新会话 · 确认后生成草稿，不自动发送")
            }
            Design.DialogAction {
                text: Design.UiText.get("从原会话提取摘要")
                quiet: true; palette.windowText: Design.Theme.accent
                onClicked: dialog.extract()
            }
        }
        Design.InterfaceLabel {
            visible: dialog.extracted
            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Design.Theme.captionSize
            color: Design.Theme.secondary
            text: Design.UiText.get("仅摘录首条可用提问和最近可用回复，各最多 240 字，请核对。")
        }
        ScrollView {
            Layout.fillWidth: true; Layout.fillHeight: true; Layout.minimumHeight: 0
            contentWidth: availableWidth; clip: true
            ColumnLayout {
                width: parent.width; spacing: dialog.height < 580 ? 6 : 14
                RowLayout {
                    Layout.fillWidth: true
                    Design.InterfaceLabel { Layout.preferredWidth: 86; text: Design.UiText.get("接收账号") }
                    Design.DialogSelect {
                        id: receiver
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        model: dialog.choices.map(p=>p.name)
                        Accessible.name: Design.UiText.get("接收账号")
                        onActivated: modelId.text = dialog.selected.model || ""
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    Design.InterfaceLabel { Layout.preferredWidth: 86; text: Design.UiText.get("模型") }
                    Design.DialogInput {
                        id: modelId
                        Layout.fillWidth: true; Layout.minimumWidth: 0; maximumLength: 128
                        Accessible.name: Design.UiText.get("模型")
                        placeholderText: Design.UiText.get([3,6].includes(dialog.selected.kind) ? "模型 ID" : "留空使用 Agent 默认模型")
                    }
                }
                Repeater {
                    id: fields
                    model: dialog.captions
                    delegate: RowLayout {
                        required property string modelData
                        property alias value: entry.text
                        Layout.fillWidth: true
                        Design.InterfaceLabel { Layout.preferredWidth: 86; text: Design.UiText.get(parent.modelData) }
                        Design.DialogInput {
                            id: entry
                            Layout.fillWidth: true; Layout.minimumWidth: 0
                            maximumLength: 1200
                            Accessible.name: Design.UiText.get(parent.modelData)
                            placeholderText: Design.UiText.get(parent.modelData === "目标" ? "下一位模型要完成什么？" : "可选")
                        }
                    }
                }
            }
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Design.Theme.captionSize
            textFormat: Text.PlainText; color: dialog.failure ? Design.Theme.danger : Design.Theme.secondary
            text: dialog.failure ? Design.UiText.error(dialog.failure) :
                Design.UiText.get(dialog.choices.length ? "只交接以上文字，不携带历史、附件、工具记录或写入权限。" : "请先在账号与用量中添加可用账号。")
        }
    }
    footer: Design.WorkbenchDialogActions {
        primaryText: Design.UiText.get("创建草稿")
        primaryEnabled: !!dialog.selected.id && !dialog.controller.agent.busy && !!dialog.field(0)?.value.trim()
        onCancelled: dialog.close()
        onPrimaryRequested: dialog.createDraft()
    }
}
