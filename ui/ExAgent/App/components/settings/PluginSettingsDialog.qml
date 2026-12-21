pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

// 插件仅贡献数据。宿主拥有控件、校验提示、主题和保存动作，不执行插件提供的QML。
Design.WorkbenchDialog {
    id: dialog
    required property var service
    title: "插件设置"
    modal: true; parent: Overlay.overlay; anchors.centerIn: parent
    standardButtons: Dialog.Cancel
    property string pluginId
    property string versionHash
    property var schema: ({})
    property var draft: ({})
    property int revision: 0
    property string failure
    property bool stale: false
    function label(value) {
        const language = AppearanceRegistry.language
        if (typeof value === "string") return Design.UiText.get(value)
        return value ? value[language] || value[language.split("-")[0]] || value.default || "" : ""
    }
    function change(id, value) { const next = Object.assign({},draft); next[id] = value; draft = next }
    function begin(id, hash) {
        const response=service.operate("settings",{id:id,hash:hash})
        if (!response.ok) return response.error
        pluginId=id; versionHash=hash; schema=response.result.schema
        draft=response.result.values; revision=response.result.revision; failure=""; stale=false; open()
        return ""
    }
    Connections {
        target: dialog.service
        function onChanged() {
            if (!dialog.visible) return
            const response=dialog.service.operate("settings",{id:dialog.pluginId,hash:dialog.versionHash})
            if (!response.ok) { dialog.stale=true; dialog.failure=response.error }
            // 不覆盖正在编辑的草稿；并发保存由宿主revision校验拒绝。
        }
    }
    contentItem: ScrollView {
        id: scroll
        clip: true; contentWidth: availableWidth
        implicitHeight: Math.min(body.implicitHeight,dialog.maximumBodyHeight)
        ColumnLayout {
            id: body
            width: scroll.availableWidth; spacing: 12
            Design.InterfaceLabel { Layout.fillWidth:true; wrapMode:Text.Wrap; textFormat:Text.PlainText; text:dialog.label(dialog.schema.title); font.weight:Font.Medium }
            Design.InterfaceLabel { Layout.fillWidth:true; wrapMode:Text.Wrap; text:Design.UiText.get("仅此插件当前版本的全局偏好；保存后下次读取生效。不要填写密码或密钥。"); color:Design.Theme.secondary }
            Repeater {
                model:dialog.schema.fields || []
                delegate: ColumnLayout {
                    id: field
                    required property var modelData
                    Layout.fillWidth:true; spacing:6
                    Design.InterfaceLabel { Layout.fillWidth:true; wrapMode:Text.Wrap; textFormat:Text.PlainText; text:dialog.label(field.modelData.title) }
                    Design.InterfaceLabel { Layout.fillWidth:true; visible:!!text; wrapMode:Text.Wrap; textFormat:Text.PlainText; text:dialog.label(field.modelData.description); color:Design.Theme.secondary }
                    Design.DialogInput {
                        Layout.fillWidth:true; visible:field.modelData.kind===1
                        enabled:!dialog.stale
                        maximumLength:field.modelData.maxLength || 4096
                        text:String(dialog.draft[field.modelData.id] ?? "")
                        Accessible.name:dialog.label(field.modelData.title)
                        onTextEdited:dialog.change(field.modelData.id,text)
                    }
                    Design.InterfaceLabel {
                        Layout.fillWidth:true; visible:field.modelData.kind===2; wrapMode:Text.Wrap
                        text:Design.UiText.format("整数范围：%1 至 %2",[field.modelData.minimum,field.modelData.maximum])
                        color:Design.Theme.secondary
                    }
                    Design.DialogInput {
                        Layout.fillWidth:true; visible:field.modelData.kind===2
                        enabled:!dialog.stale
                        text:String(dialog.draft[field.modelData.id] ?? "")
                        inputMethodHints:Qt.ImhFormattedNumbersOnly
                        Accessible.name:dialog.label(field.modelData.title)
                        onTextEdited:dialog.change(field.modelData.id,/^-?\d+$/.test(text) ? Number(text) : text)
                    }
                    Design.DialogSelect {
                        Layout.fillWidth:true; visible:field.modelData.kind===3
                        enabled:!dialog.stale
                        model:(field.modelData.options || []).map(o=>dialog.label(o.title))
                        currentIndex:(field.modelData.options || []).findIndex(o=>o.value===dialog.draft[field.modelData.id])
                        Accessible.name:dialog.label(field.modelData.title)
                        onActivated:dialog.change(field.modelData.id,field.modelData.options[currentIndex].value)
                    }
                }
            }
            Design.InterfaceLabel { Layout.fillWidth:true; visible:!!dialog.failure; wrapMode:Text.Wrap; textFormat:Text.PlainText; text:Design.UiText.error(dialog.failure); color:Design.Theme.danger }
        }
    }
    footer: Design.WorkbenchDialogActions {
        primaryText: "保存设置"; primaryEnabled:!dialog.stale
        secondaryText: dialog.stale ? "" : "恢复默认值"
        onCancelled:dialog.close()
        onSecondaryRequested: {
            const values={}; (dialog.schema.fields || []).forEach(f=>values[f.id]=f.default)
            dialog.draft=values; dialog.failure=""
        }
        onPrimaryRequested: {
            const response=dialog.service.operate("save-settings",{id:dialog.pluginId,hash:dialog.versionHash,values:dialog.draft,revision:dialog.revision})
            if (response.ok) dialog.close()
            else dialog.failure=response.error
        }
    }
}
