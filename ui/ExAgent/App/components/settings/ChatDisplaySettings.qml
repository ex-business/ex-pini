pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import ExAgent.Chat
import ExAgent.App as Design
Design.WorkbenchDialog {
    id: dialog
    title: "聊天显示设置"
    modal: true; parent: Overlay.overlay; anchors.centerIn: parent
    property string projectId
    property string editingProject
    property int scope: 1
    property int expected: 0
    property var draft: ({})
    property string failure
    property var incoming: ({})
    readonly property var defaults: ChatConfiguration.snapshot("").defaults
    readonly property bool outdated: expected !== ChatConfiguration.revision
    function resetValue(key) {
        const next=Object.assign({},draft)
        if (scope===2) delete next[key]
        else next[key]=defaults[key]
        draft=next
    }
    function valueTitle(key) {
        return ({textWidth:"正文最大宽度",linePercent:"正文行距",codeFontSize:"代码块字号",foldMode:"新工具分组默认状态",followMode:"新消息跟随"})[key] || key
    }
    function valueText(key,value) {
        if(key==="textWidth" || key==="codeFontSize") return value+" px"
        if(key==="linePercent") return value+"%"
        if(key==="foldMode") return Design.UiText.get(value===1 ? "展开" : "折叠")
        return Design.UiText.get(value===1 ? "在底部时自动跟随" : "手动回到最新消息")
    }
    function resetAll() { draft=scope===1 ? Object.assign({},defaults) : {} }
    function loadScope() {
        const snapshot=ChatConfiguration.snapshot(editingProject)
        expected=snapshot.revision
        draft=Object.assign({},scope===1 ? snapshot.global : snapshot.overrides)
        failure=snapshot.writable ? "" : ChatConfiguration.error; incoming={}
    }
    function begin() { editingProject=projectId; scope=1; loadScope(); open() }
    function set(key,value) { const next=Object.assign({},draft);next[key]=value;draft=next }
    function effective(key) { return draft[key] ?? ChatConfiguration.snapshot(editingProject).global[key] }
    FileDialog {
        id: importFile; title:Design.UiText.get("导入聊天显示配置"); nameFilters:["JSON (*.json)"]
        onAccepted: {
            const candidate=ChatConfiguration.previewImport(selectedFile)
            if (!candidate.format) dialog.failure=ChatConfiguration.error
            else if (candidate.scope!==dialog.scope) dialog.failure="导入文件作用域与当前选择不同，请切换作用域后重试。"
            else {dialog.incoming=candidate;dialog.failure="";importReview.open()}
        }
    }
    FileDialog {
        id: exportFile; title:Design.UiText.get("导出聊天显示配置"); fileMode:FileDialog.SaveFile
        defaultSuffix:"json"; nameFilters:["JSON (*.json)"]
        onAccepted: if(!ChatConfiguration.exportConfig(selectedFile,dialog.scope,dialog.editingProject)) dialog.failure=ChatConfiguration.error
    }
    Design.WorkbenchDialog {
        id: importReview; title:"预览导入配置"; modal:true; parent:Overlay.overlay; anchors.centerIn:parent
        contentItem: ColumnLayout {
            Design.InterfaceLabel { Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get("仅导入下列显示参数；加载到草稿后仍需点击保存。") }
            Repeater {
                model:dialog.scope===1 ? Object.keys(dialog.defaults) : ["textWidth","linePercent"]
                delegate: Design.InterfaceLabel { required property string modelData; Layout.fillWidth:true;wrapMode:Text.Wrap;textFormat:Text.PlainText;text:Design.UiText.get(dialog.valueTitle(modelData))+": "+dialog.valueText(modelData,dialog.effective(modelData))+" → "+dialog.valueText(modelData,(dialog.incoming.values || {})[modelData] ?? ChatConfiguration.snapshot(dialog.editingProject).global[modelData])+((dialog.incoming.values || {})[modelData]===undefined ? " · "+Design.UiText.get("使用全局值") : "") }
            }
        }
        footer:Design.WorkbenchDialogActions {
            primaryText:"载入草稿"; onCancelled:importReview.close()
            onPrimaryRequested:{ dialog.draft=Object.assign({},dialog.incoming.values); importReview.close() }
        }
    }
    Design.WorkbenchDialog {
        id: reloadReview;title:"重新加载配置";modal:true;parent:Overlay.overlay;anchors.centerIn:parent
        contentItem: Design.InterfaceLabel { wrapMode:Text.Wrap;text:Design.UiText.get("重新加载会放弃当前未保存草稿，读取最新保存的配置。"); }
        footer:Design.WorkbenchDialogActions {
            primaryText:"重新加载";onCancelled:reloadReview.close()
            onPrimaryRequested:{
                ChatConfiguration.reload()
                // 读取失败仍保留用户草稿，不能把旧内存值当作重载成功。
                if(ChatConfiguration.snapshot(dialog.editingProject).writable) dialog.loadScope()
                else dialog.failure=ChatConfiguration.error
                reloadReview.close()
            }
        }
    }
    contentItem: ScrollView {
        id: scroll;clip:true;contentWidth:availableWidth
        implicitHeight:Math.min(body.implicitHeight,dialog.maximumBodyHeight)
        ColumnLayout {
            id:body;width:scroll.availableWidth;spacing:12
            Design.DialogSelect {
                Layout.fillWidth:true;model:dialog.editingProject ? ["全局设置","当前项目覆盖"] : ["全局设置"]
                translateOptions:true;currentIndex:dialog.scope-1
                onActivated:{dialog.scope=currentIndex+1;dialog.loadScope()}
            }
            Design.InterfaceLabel { Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get("修改先保存在草稿中；保存后生效。切换作用域会放弃当前未保存草稿。");color:Design.Theme.secondary }
            Design.InterfaceLabel { Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get(dialog.scope===1 ? "项目宽度与行距覆盖优先于全局；折叠和跟随始终使用全局设置。" : "仅覆盖当前项目的宽度与行距；移除覆盖后重新使用全局值。");color:Design.Theme.secondary }
            Design.ConfigurationValueHeader {
                Layout.fillWidth:true; title:"正文最大宽度"; detail:dialog.effective("textWidth")+" px"
                projectScope:dialog.scope===2
                source:projectScope ? (dialog.draft.textWidth===undefined ? "来源：全局" : "来源：项目覆盖") : ""
                canReset:projectScope ? dialog.draft.textWidth!==undefined : dialog.draft.textWidth!==dialog.defaults.textWidth
                onResetRequested:dialog.resetValue("textWidth")
            }
            Slider { Layout.fillWidth:true;from:480;to:1100;stepSize:20;value:dialog.effective("textWidth");Accessible.name:Design.UiText.get("正文最大宽度");onMoved:dialog.set("textWidth",Math.round(value)) }
            Design.ConfigurationValueHeader {
                Layout.fillWidth:true; title:"正文行距"; detail:dialog.effective("linePercent")+"%"
                projectScope:dialog.scope===2
                source:projectScope ? (dialog.draft.linePercent===undefined ? "来源：全局" : "来源：项目覆盖") : ""
                canReset:projectScope ? dialog.draft.linePercent!==undefined : dialog.draft.linePercent!==dialog.defaults.linePercent
                onResetRequested:dialog.resetValue("linePercent")
            }
            Slider { Layout.fillWidth:true;from:120;to:200;stepSize:10;value:dialog.effective("linePercent");Accessible.name:Design.UiText.get("正文行距");onMoved:dialog.set("linePercent",Math.round(value)) }
            Design.ConfigurationValueHeader { Layout.fillWidth:true;visible:dialog.scope===1;title:"代码块字号";detail:dialog.effective("codeFontSize")+" px";canReset:dialog.draft.codeFontSize!==dialog.defaults.codeFontSize;onResetRequested:dialog.resetValue("codeFontSize") }
            Slider { visible:dialog.scope===1;Layout.fillWidth:true;from:10;to:22;stepSize:1;value:dialog.effective("codeFontSize");Accessible.name:Design.UiText.get("代码块字号");onMoved:dialog.set("codeFontSize",Math.round(value)) }
            Design.ConfigurationValueHeader { Layout.fillWidth:true;visible:dialog.scope===1;title:"新工具分组默认状态";canReset:dialog.draft.foldMode!==dialog.defaults.foldMode;onResetRequested:dialog.resetValue("foldMode") }
            Design.DialogSelect { visible:dialog.scope===1;Layout.fillWidth:true;model:["展开","折叠"];translateOptions:true;currentIndex:dialog.effective("foldMode")-1;onActivated:dialog.set("foldMode",currentIndex+1) }
            Design.ConfigurationValueHeader { Layout.fillWidth:true;visible:dialog.scope===1;title:"新消息跟随";canReset:dialog.draft.followMode!==dialog.defaults.followMode;onResetRequested:dialog.resetValue("followMode") }
            Design.DialogSelect { visible:dialog.scope===1;Layout.fillWidth:true;model:["在底部时自动跟随","手动回到最新消息"];translateOptions:true;currentIndex:dialog.effective("followMode")-1;onActivated:dialog.set("followMode",currentIndex+1) }
            Design.InterfaceLabel { Layout.fillWidth:true;visible:dialog.outdated;wrapMode:Text.Wrap;text:Design.UiText.get("配置已被其他窗口更新，当前草稿保留。请重新加载后修改。");color:Design.Theme.danger }
            Design.DialogAction { visible:dialog.outdated || !!dialog.failure;text:Design.UiText.get("重新加载已保存配置");onClicked:reloadReview.open() }
            Flow {
                Layout.fillWidth:true;spacing:8
                Design.DialogAction { text:Design.UiText.get("导入…");onClicked:importFile.open() }
                Design.DialogAction { text:Design.UiText.get("导出已保存配置…");onClicked:exportFile.open() }
                Design.DialogAction { text:Design.UiText.get(dialog.scope===1 ? "恢复默认值" : "移除项目覆盖");onClicked:dialog.resetAll() }
            }
            Design.InterfaceLabel { Layout.fillWidth:true;visible:!!dialog.failure;wrapMode:Text.Wrap;textFormat:Text.PlainText;text:Design.UiText.get(dialog.failure);color:Design.Theme.danger }
        }
    }
    footer:Design.WorkbenchDialogActions {
        primaryText:"保存设置";onCancelled:dialog.close()
        onPrimaryRequested:{if(ChatConfiguration.apply(dialog.scope,dialog.editingProject,dialog.draft,dialog.expected))dialog.close();else dialog.failure=ChatConfiguration.error}
    }
}
