pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 阅读历史成果不切换员工或当前执行会话；版本选择只改变此阅读器的冻结任务。
Design.NodeDocumentReader {
    id:root
    property string sourceTaskId:""
    property string selectedTaskId:""
    taskId:selectedTaskId || sourceTaskId
    function refresh(){
        if(!visible || !memberId || !sourceTaskId)return
        const runtime=controller.teamRuntime
        const nextVersions=runtime.employeeDocumentVersions(memberId,sourceTaskId)
        if(JSON.stringify(versions)!==JSON.stringify(nextVersions))versions=nextVersions
        if(!versions.some(v=>v.id===taskId)){document=({});failure=Design.UiText.get("成果尚未生成，可查看讨论与执行记录。");return}
        const next=runtime.employeeTaskDetails(memberId,taskId,"")
        if(JSON.stringify(document)!==JSON.stringify(next.document || {}))document=next.document || ({})
        failure=next.error || ""
    }
    onSourceTaskIdChanged:{selectedTaskId="";document=({});Qt.callLater(refresh)}
    onMemberIdChanged:{selectedTaskId="";document=({});Qt.callLater(refresh)}
    onVisibleChanged:if(visible)Qt.callLater(refresh)
    onVersionRequested:task=>{selectedTaskId=task;refresh()}
    onRefreshRequested:refresh()
    Component.onCompleted:refresh()
}
