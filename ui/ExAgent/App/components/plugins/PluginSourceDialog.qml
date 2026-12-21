pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
Design.WorkbenchDialog {
    id: root
    required property QtObject controller
    // 宿主以可替换的QObject服务暴露插件接口，QML不依赖具体插件实现类型。
    readonly property var pluginService: controller.plugins
    property var isInstalled
    property var sources: []
    property var items: []
    property var candidate: ({})
    property string requestId
    property int requestKind: 0
    property string errorText
    signal installed()
    onClosed: {
        if (requestId) api("cancel-acquisition", {id: requestId})
        requestId = ""
    }
    title: Design.UiText.get("从 Git 或插件目录安装")
    anchors.centerIn: Overlay.overlay
    sizeClass: Design.WorkbenchDialog.Wide
    modal: true
    standardButtons: Dialog.Close
    function api(action,params) {
        const result=root.pluginService.operate(action,params||{})
        errorText=result.ok?"":result.error
        return result.ok?result.result:null
    }
    function begin() { const result=api("sources",{});sources=result?.items||[];candidate={};requestId="";open() }
    function pending(result,kind) { if(result){requestId=result.request;requestKind=kind;candidate={}} }
    Timer {
        interval: 180; repeat: true; running: root.visible && !!root.requestId
        onTriggered: {
            const result=root.api("acquisition",{id:root.requestId})
            if(!result){root.requestId="";return}
            if(result.state<3)return
            root.requestId=""
            if(result.state!==3){root.errorText=result.error;return}
            if(root.requestKind===1)root.items=result.result.items||[]
            else root.candidate=result.result
        }
    }
    contentItem: ScrollView {
        implicitHeight: Math.min(560,root.maximumBodyHeight)
        clip: true
        ColumnLayout {
            width: root.availableWidth; spacing: 10
            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.secondary; text: Design.UiText.get("只下载固定提交，不检出、不运行仓库代码；安装后仍需确认版本能力。") }
            Design.DialogSelect { id: kind; Layout.fillWidth: true; model: [Design.UiText.get("Git 固定提交"),Design.UiText.get("插件目录源")]; onCurrentIndexChanged: root.candidate={} }
            Design.DialogInput { id: gitUrl; Layout.fillWidth: true; visible: kind.currentIndex===0; placeholderText: Design.UiText.get("HTTPS Git 地址或显式本地 file URL") }
            Design.DialogInput { id: commit; Layout.fillWidth: true; visible: kind.currentIndex===0; placeholderText: Design.UiText.get("完整固定提交 SHA") }
            Design.DialogAction { visible: kind.currentIndex===0; text: Design.UiText.get("获取固定版本"); enabled: !root.requestId; onClicked: root.pending(root.api("acquire",{kind:1,url:gitUrl.text,commit:commit.text}),2) }
            Label { visible: kind.currentIndex===1; text: Design.UiText.get("配置插件目录"); font.bold: true }
            Design.DialogInput { id: sourceName; Layout.fillWidth: true; visible: kind.currentIndex===1; placeholderText: Design.UiText.get("目录名称") }
            Design.DialogInput { id: sourceUrl; Layout.fillWidth: true; visible: kind.currentIndex===1; placeholderText: Design.UiText.get("HTTPS 目录索引地址") }
            Design.DialogAction { visible: kind.currentIndex===1; text: Design.UiText.get("添加目录源"); enabled: !root.requestId; onClicked: {if(root.api("add-source",{name:sourceName.text,url:sourceUrl.text})){root.sources=root.api("sources",{})?.items||[]}} }
            Design.DialogSelect { id: source; Layout.fillWidth: true; visible: kind.currentIndex===1; model: root.sources; textRole: "name"; valueRole: "id" }
            Design.DialogAction { visible: kind.currentIndex===1; text: Design.UiText.get("浏览目录"); enabled: !!source.currentValue && !root.requestId; onClicked: root.pending(root.api("browse",{source:source.currentValue}),1) }
            Design.DialogSelect { id: entry; Layout.fillWidth: true; visible: kind.currentIndex===1; model: root.items.map(x=>({title:Design.UiText.get(x.name)+" · "+x.version,id:x.id+"@"+x.version})); textRole: "title"; valueRole: "id" }
            Design.DialogAction { visible: kind.currentIndex===1; text: Design.UiText.get("获取所选版本"); enabled: !!entry.currentValue && !root.requestId; onClicked: root.pending(root.api("acquire",{kind:2,source:source.currentValue,item:entry.currentValue}),2) }
            Label { visible: !!root.requestId; text: Design.UiText.get("正在获取并校验，未执行插件代码…"); color: Design.Theme.secondary }
            Design.DialogAction { visible: !!root.requestId; text: Design.UiText.get("取消获取"); onClicked: root.api("cancel-acquisition",{id:root.requestId}) }
            Label { Layout.fillWidth: true; visible: !!root.errorText; text: Design.UiText.error(root.errorText); textFormat: Text.PlainText; color: Design.Theme.danger; wrapMode: Text.Wrap }
            Label { Layout.fillWidth: true; visible: !!root.candidate.hash; text: Design.UiText.get(root.candidate.manifest?.name||"")+" · "+(root.candidate.manifest?.version||""); textFormat: Text.PlainText; font.bold: true }
            Design.DialogInput { Layout.fillWidth: true; visible: !!root.candidate.hash; text: root.candidate.hash||""; readOnly: true; selectByMouse: true }
            Label { Layout.fillWidth: true; visible: !!root.candidate.hash; text: root.candidate.manifest?.capabilities?.join(" · ")||Design.UiText.get("无宿主能力"); textFormat: Text.PlainText; wrapMode: Text.Wrap; color: Design.Theme.secondary }
            Design.DialogAction { visible: !!root.candidate.directory; text: Design.UiText.get("安装候选版本，保持待授权"); primary: true; onClicked: { const action=root.isInstalled("local."+root.candidate.manifest.id)?"upgrade":"install";if(root.api(action,{directory:root.candidate.directory})){root.installed();root.close()} } }
        }
    }
}
