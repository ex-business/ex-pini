pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design
// 保留原弹框入口，阅读与批注逻辑统一复用节点阅读器。
Design.WorkbenchDialog {
    id:dialog
    required property var controller
    property string releaseId:""
    property string taskId:""
    property var document:({})
    signal executionRequested(string task)
    function present(release,task){releaseId=release;taskId=task;document=controller.teamRuntime.projectVersionDocument(release,task);if(document.id)open()}
    title:document.title || Design.UiText.get("节点文档")
    sizeClass:Design.WorkbenchDialog.Tool
    anchors.centerIn:Overlay.overlay
    contentItem:Design.NodeDocumentReader {controller:dialog.controller;releaseId:dialog.releaseId;taskId:dialog.taskId;document:dialog.document;versions:dialog.document.versions || [];canQuote:dialog.document.canQuote===true && dialog.controller.projects.writable
        onVersionRequested:task=>dialog.present(dialog.releaseId,task)
        onQuoteRequested:(reference,task,digest)=>{
            const current=dialog.controller.teamRuntime.projectVersionDocument(dialog.releaseId,task)
            if(current.digest!==digest || !current.canQuote || !current.session || !dialog.controller.projects.writable)return
            dialog.controller.selectSession(current.session)
            if(dialog.controller.currentSessionId!==current.session)return
            dialog.controller.draft=dialog.controller.draft+(dialog.controller.draft.length?"\n\n":"")+reference
            dialog.close()
        }
        onRefreshRequested:dialog.document=dialog.controller.teamRuntime.projectVersionDocument(dialog.releaseId,dialog.taskId);onExecutionRequested:task=>{dialog.close();dialog.executionRequested(task)}}
    footer:Design.WorkbenchDialogActions {primaryText:Design.UiText.get("完成");onPrimaryRequested:dialog.close();onCancelled:dialog.close()}
}
