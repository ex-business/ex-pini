pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import ExAgent.Chat

Pane {
    id:root
    required property ChatController controller
    required property string messageId
    property string sessionId:controller.currentSessionId
    readonly property var runtime:controller.teamRuntime
    property var preview:({})
    property bool expanded:false
    readonly property bool hasProposal:Object.keys(preview).length>0
    readonly property bool formatted:preview.state===0 || preview.state===1
    visible:hasProposal
    padding:0
    implicitHeight:visible?contentItem.implicitHeight+topPadding+bottomPadding:0
    background:Rectangle {color:Design.Theme.background}
    function refresh(){
        if(runtime && sessionId && messageId){
            preview=runtime.previewConfigurationProposal(sessionId,messageId)
            if(Object.keys(preview).length===0 && runtime.triggers)preview=runtime.triggers.preview(sessionId,messageId)
        } else preview=({})
    }
    function fieldTitle(value){
        const names={name:"名称",description:"需求说明",acceptance:"验收标准",responsibility:"职责",skills:"技能",adapter:"执行方式",model:"模型",state:"状态",connection:"来源连接",routeMode:"会话路由",aggregationMs:"聚合窗口（毫秒）",capacity:"并行容量",schedule:"时间规则",condition:"条件规则",flowVersion:"固定流程版本",teamId:"团队",positionId:"职位",gradeId:"职级",organizationId:"组织",kind:"节点类型",employee:"数字员工",limit:"循环上限",prompt:"任务说明",join:"汇合节点",x:"水平位置",y:"垂直位置"}
        return value.split(" · ").map(v=>Design.UiText.get(names[v] || v)).join(" · ")
    }
    onFormattedChanged:if(messageId)controller.messages.setProposalPresentation(messageId,formatted)
    onSessionIdChanged:{preview=({});refreshTimer.restart()}
    onMessageIdChanged:{preview=({});refreshTimer.restart()}
    Component.onCompleted:refresh()
    Connections {target:root.controller.teamRuntime;function onChanged(){refreshTimer.restart()}}
    Connections {target:root.controller.agent;function onChanged(){if(!root.controller.agent.busy)refreshTimer.restart()}}
    Timer {id:refreshTimer;interval:160;onTriggered:root.refresh()}
    contentItem:ColumnLayout {
        spacing:12
        RowLayout {
            Layout.fillWidth:true;spacing:8
            Design.Icon {name:root.preview.state===1?"check":"file";implicitWidth:16;implicitHeight:16}
            Label {Layout.fillWidth:true;text:Design.UiText.get(root.preview.state===1?"方案已应用":"配置变更预览");font.pixelSize:13;font.weight:Font.Medium;color:Design.Theme.text}
            Label {visible:root.preview.state===0;text:Design.UiText.get(root.preview.reconcile===1?"待核对回执":"尚未生效");font.pixelSize:12;color:Design.Theme.accent}
        }
        Label {visible:!!root.preview.scope;Layout.fillWidth:true;text:root.preview.scope || "";textFormat:Text.PlainText;font.pixelSize:12;color:Design.Theme.secondary;wrapMode:Text.Wrap}
        RowLayout {
            visible:root.formatted && root.width>=560;Layout.fillWidth:true;spacing:16
            Label {Layout.preferredWidth:Math.max(100,(root.availableWidth-32)*0.24);text:Design.UiText.get("字段");font.pixelSize:12;color:Design.Theme.secondary}
            Label {Layout.fillWidth:true;Layout.preferredWidth:1;text:Design.UiText.get("当前值");font.pixelSize:12;color:Design.Theme.secondary}
            Label {Layout.fillWidth:true;Layout.preferredWidth:1;text:Design.UiText.get("拟修改值");font.pixelSize:12;color:Design.Theme.secondary}
        }
        Repeater {
            // 默认隐藏画布坐标等排版细节，完整差异仍可展开审阅。
            model:(root.preview.rows || []).filter(row=>root.expanded || !["x","y"].includes(row.field.split(" · ").pop()))
            delegate:ColumnLayout {
                id:entry
                required property var modelData
                Layout.fillWidth:true;spacing:8
                Rectangle {Layout.fillWidth:true;implicitHeight:1;color:Design.Theme.border}
                GridLayout {
                    Layout.fillWidth:true;columns:root.width>=560?3:1;columnSpacing:16;rowSpacing:6
                    Label {Layout.preferredWidth:root.width>=560?(root.availableWidth-32)*0.24:-1;Layout.minimumWidth:0;Layout.maximumWidth:root.width>=560?(root.availableWidth-32)*0.24:2147483647;Layout.fillWidth:true;text:root.fieldTitle(entry.modelData.field);textFormat:Text.PlainText;wrapMode:Text.Wrap;font.pixelSize:12;color:Design.Theme.secondary}
                    Label {Layout.fillWidth:true;Layout.minimumWidth:0;Layout.preferredWidth:root.width>=560?(root.availableWidth-32)*0.38:-1;Layout.maximumWidth:root.width>=560?(root.availableWidth-32)*0.38:2147483647;text:entry.modelData.enumLabels===1?Design.UiText.get(entry.modelData.before):entry.modelData.before;textFormat:Text.PlainText;wrapMode:Text.Wrap;font.pixelSize:13;color:Design.Theme.secondary;maximumLineCount:root.expanded?2147483647:5;elide:Text.ElideRight}
                    Label {Layout.fillWidth:true;Layout.minimumWidth:0;Layout.preferredWidth:root.width>=560?(root.availableWidth-32)*0.38:-1;Layout.maximumWidth:root.width>=560?(root.availableWidth-32)*0.38:2147483647;text:entry.modelData.enumLabels===1?Design.UiText.get(entry.modelData.after):entry.modelData.after;textFormat:Text.PlainText;wrapMode:Text.Wrap;font.pixelSize:13;color:Design.Theme.accent;maximumLineCount:root.expanded?2147483647:5;elide:Text.ElideRight}
                }
            }
        }
        Design.DialogAction {visible:root.formatted && (root.preview.rows || []).length>0;quiet:true;text:Design.UiText.get(root.expanded?"收起差异":"展开完整差异");onClicked:root.expanded=!root.expanded}
        Label {visible:root.preview.state===0;Layout.fillWidth:true;text:Design.UiText.get(root.preview.kind===6?"新触发器先保存草稿；启用需另行确认，原运行继续使用固定规则。":root.preview.kind===5?"仅保存明确范围的员工技能与记忆；不扩大权限，不修改已有任务。":root.preview.kind===2?"确认后保存为新流程版本；正在执行的批次继续使用原版本。":root.preview.kind>=3?"确认后保存需求草稿；保留当前会话，不自动启动任务。":"仅调整当前团队，不扩大项目权限；模型变更后需在任职配置中重新绑定，原回合不切换。");wrapMode:Text.Wrap;font.pixelSize:12;color:Design.Theme.secondary}
        Label {visible:!!root.preview.error;Layout.fillWidth:true;text:Design.UiText.error(root.preview.error || "");textFormat:Text.PlainText;wrapMode:Text.Wrap;font.pixelSize:13;color:Design.Theme.warning}
        RowLayout {
            Layout.fillWidth:true
            Design.DialogAction {
                visible:root.preview.state===0;primary:true
                text:Design.UiText.get(root.preview.reconcile===1?"核对并完成":root.preview.kind===4?"确认并创建需求":root.preview.kind===2?"确认并保存新版本":"确认并应用方案")
                onClicked:{confirmation.detail="";confirmation.detailIsError=false;confirmation.open()}
            }
            Design.DialogAction {visible:root.preview.state===2;quiet:true;text:Design.UiText.get("重新检查方案");onClicked:root.refresh()}
            Item {Layout.fillWidth:true}
        }
    }
    Design.WorkbenchConfirmDialog {
        id:confirmation
        title:Design.UiText.get("确认应用方案")
        message:Design.UiText.get("仅应用上方已预览的变更，不启动执行，也不修改当前运行批次。")
        contextText:root.preview.scope || ""
        primaryText:Design.UiText.get("确认应用")
        onPrimaryRequested:{
            const result=root.preview.kind===6?root.runtime.triggers.apply(root.preview.token || ""):root.runtime.applyConfigurationProposal(root.preview.token || "")
            if(result.error){detail=result.error;detailIsError=true}
            else {close();root.refresh()}
        }
    }
}
