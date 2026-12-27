pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
ColumnLayout {
    id:root
    required property var controller
    property var details:({})
    // 员工工作区采用紧凑对话样式，项目节点保留原有详情布局。
    property bool compact:false
    // 任务会话可把成果入口接在真实消息之后，其他节点视图保留原布局。
    property Component trailingContent: null
    property var rows:[]
    property var messageIds:[]
    property var opened:({})
    // 执行记录保留指令、回复与工具的上下文顺序；讨论页仍只筛选对话消息。
    function syncIds(){const next=rows.filter(row=>section!==0 || row.role===1 || row.role===2).map(row=>row.id);if(JSON.stringify(messageIds)!==JSON.stringify(next))messageIds=next}
    onRowsChanged:syncIds()
    onSectionChanged:syncIds()
    function toggle(id){const next=Object.assign({},opened);next[id]=!next[id];opened=next}
    property string cursor:""
    property string loadedRun:""
    property bool paged:false
    property string tailAfter:""
    property int section:0
    property string failure:""
    // 仅去重当前工作台已展示的同一提示，保留错误状态及重新加载入口。
    property string externalWarning: ""
    property string taskId:""
    property string releaseId:""
    property string memberId:""
    function readPage(after){return memberId?controller.teamRuntime.employeeTaskDetails(memberId,taskId,after):controller.teamRuntime.projectNodeDetails(releaseId,taskId,after)}
    signal executionRequested()
    signal reloadRequested()
    function clearConversation(reason) {
        // 失去读取权限时一并清除已加载的分页、展开状态与旧游标。
        loadedRun = ""
        rows = []
        opened = ({})
        cursor = ""
        tailAfter = ""
        paged = false
        failure = reason || ""
    }
    // 员工详情即使读取失败仍可能带有 session。原会话换绑或失去读取权时，
    // 已加载的分页和阅读器必须一起退出，不能从当前前台会话补全权限。
    function acceptsPage(page) {
        if (page.error || page.conversationError || !page.session || page.task?.id !== taskId ||
            page.session !== details.session) {
            clearConversation(page.error || page.conversationError)
            return false
        }
        return true
    }
    function reload(){
        if (!acceptsPage(details)) return
        const key=JSON.stringify([taskId, details.session, details.conversation?.run]),fresh=details.conversation?.items || []
        if(key!==loadedRun){loadedRun=key;rows=fresh;cursor=details.conversation?.next || "";paged=false;tailAfter=""}
        else {
            // 流式更新只替换已知消息，不丢弃用户已加载的后续页。
            const merged=new Map(rows.map(row=>[row.id,row]));for(const row of fresh)merged.set(row.id,row)
            rows=Array.from(merged.values()).sort((a,b)=>a.position-b.position)
            if(!paged)cursor=details.conversation?.next || ""
            else if(!cursor && details.conversation?.next)cursor=rows[rows.length-1]?.id || ""
        }
        failure=details.conversationError || ""
        if(paged)refreshTail()
    }
    onDetailsChanged:reload()
    onTaskIdChanged: {clearConversation(""); Qt.callLater(reload)}
    function more() {
        const after = cursor
        const result = readPage(after)
        if (!acceptsPage(result)) return
        const merged = new Map(rows.map(row => [row.id, row]))
        for (const row of result.conversation?.items || []) merged.set(row.id, row)
        rows = Array.from(merged.values()).sort((a,b) => a.position - b.position)
        cursor = result.conversation?.next || ""
        paged = true
        tailAfter = after
    }
    function refreshTail(){
        const result=readPage(tailAfter)
        if (!acceptsPage(result)) return
        const merged=new Map(rows.map(row=>[row.id,row]));for(const row of result.conversation?.items || [])merged.set(row.id,row)
        const next=Array.from(merged.values()).sort((a,b)=>a.position-b.position)
        if(JSON.stringify(rows)!==JSON.stringify(next))rows=next
        cursor=result.conversation?.next || ""
    }
    Timer {interval:2000;repeat:true;running:root.visible && root.paged && [1,2,3].includes(root.details.task?.state);onTriggered:root.refreshTail()}
    Label {visible:!root.compact;Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get("仅显示本次执行的实际消息与操作，不代表模型内部思考。");color:Design.Theme.muted;font.pixelSize:Design.Theme.captionSize}
    ScrollView {
        id:scroll;Layout.fillWidth:true;Layout.fillHeight:true;contentWidth:availableWidth;clip:true
        ColumnLayout {width:Math.min(scroll.availableWidth,820);x:(scroll.availableWidth-width)/2;spacing:16
            Repeater {
                model:root.messageIds
                delegate:Design.MessageFlowEntry {
                    id: messageRow
                    required property string modelData
                    record: root.rows.find(row => row.id === modelData) || ({})
                    Layout.fillWidth: true
                    controller: root.controller
                    identity: root.taskId + ":" + modelData
                    // 讨论项的界面键是组合值，不能当成会话消息 ID 查找实拍。
                    evidenceTask: root.taskId
                    threadSession: root.details.session || ""
                    employee: root.details.task?.member || root.details.task?.role || ""
                    expanded: !!root.opened[modelData]
                    onToggleRequested: root.toggle(modelData)
                    onExecutionRequested: root.executionRequested()
                }
            }
            Label {
                visible: !root.messageIds.length && !root.failure
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: Design.UiText.get(root.section === 1 && [2, 3].includes(root.details.task?.state)
                    ? "正在等待员工的第一条执行记录…" : "暂无此类记录")
                color: Design.Theme.secondary
                font.pixelSize: Design.Theme.bodySize
            }
            Design.DialogAction {visible:!!root.cursor;text:Design.UiText.get("加载更多记录");onClicked:root.more()}
            Loader { Layout.fillWidth:true; active:root.trailingContent!==null; sourceComponent:root.trailingContent }
            Design.DialogAction {
                visible: !!root.taskId && !!root.failure
                text: Design.UiText.get("重新加载")
                onClicked: root.reloadRequested()
            }
            Design.InterfaceLabel {visible:!!root.failure && (!root.externalWarning || text !== root.externalWarning);Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.error(root.failure);color:Design.Theme.warning}
        }
    }
}
