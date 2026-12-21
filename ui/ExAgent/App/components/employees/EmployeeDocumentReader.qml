pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 阅读历史成果不切换员工或当前执行会话；版本选择只改变此阅读器的冻结任务。
Design.NodeDocumentReader {
    id:root
    property string sourceTaskId:""
    property string selectedTaskId:""
    property string acceptanceId: ""
    property string sourceDigest: ""
    readonly property bool legacyReport: !!acceptanceId && !memberId
    function legacySource() {
        if (!legacyReport || controller.previewMode) return null
        const source = controller.teamRuntime.participationContext(controller.currentSessionId)
        return source.kind === 2 && source.id === acceptanceId && source.task === sourceTaskId
                && source.reportDigest === sourceDigest && !source.reportMember ? source : null
    }
    function accessCurrent() {
        if (legacyReport) return !!legacySource()
        const allowed = availableVersions()
        return allowed.some(v => v.id === sourceTaskId && (!v.digest || !sourceDigest || v.digest === sourceDigest))
                && allowed.some(v => v.id === taskId && (!v.digest || v.digest === document.digest))
    }
    function availableVersions() {
        return acceptanceId ? controller.teamRuntime.acceptanceReportVersions(acceptanceId)
                            : controller.teamRuntime.employeeDocumentVersions(memberId,sourceTaskId)
    }
    taskId:selectedTaskId || sourceTaskId
    function refresh(){
        if (!visible || !sourceTaskId) return
        // 旧执行没有员工快照时沿用原报告，只读当前轮，不推测员工或授予批注、引用权限。
        if (legacyReport) {
            const source = legacySource()
            document = source ? {id: sourceTaskId, digest: sourceDigest, source: source.report, readOnly: true} : {}
            versions = source ? [{id: sourceTaskId, revision: source.round}] : []
            failure = source ? Design.UiText.get("历史报告缺少员工信息，仅支持只读查看。")
                             : Design.UiText.get("原会话当前不可用")
            return
        }
        if (!memberId) { document = ({}); versions = []; return }
        const runtime=controller.teamRuntime
        const nextVersions=availableVersions()
        if(JSON.stringify(versions)!==JSON.stringify(nextVersions))versions=nextVersions
        const selected = versions.find(v => v.id === taskId)
        if (!selected || !versions.some(v => v.id === sourceTaskId)){document=({});failure=Design.UiText.get("成果尚未生成，可查看讨论与执行记录。");return}
        const next=runtime.employeeTaskDetails(memberId,taskId,"")
        // 历史执行只能展示对应的原始成果，不能在刷新期间继续显示上一轮。
        const expected = selected.digest || (taskId === sourceTaskId ? sourceDigest : "")
        if (!next.document?.digest || (expected && next.document.digest !== expected)) {
            document = ({})
            failure = next.error || Design.UiText.get("文档版本已变化或不属于此版本，请重新打开成果后批注。")
            return
        }
        if(JSON.stringify(document)!==JSON.stringify(next.document))document=next.document
        failure=next.error || ""
    }
    onSourceTaskIdChanged:{selectedTaskId="";document=({});Qt.callLater(refresh)}
    onMemberIdChanged:{selectedTaskId="";document=({});Qt.callLater(refresh)}
    onVisibleChanged:if(visible)Qt.callLater(refresh)
    onVersionRequested:task=>{selectedTaskId=task;refresh()}
    onRefreshRequested:refresh()
    Component.onCompleted:refresh()
}
