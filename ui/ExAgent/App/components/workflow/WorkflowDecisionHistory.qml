pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id: root
    required property var runtime
    required property var runs
    required property string project
    signal closed()
    signal runRequested(string run)
    property bool messages: false
    property string initialRun: ""
    property string selected: ""
    property string failure: ""
    signal sessionRequested(string session,string task)
    property var record: ({})
    spacing: 12
    // 下拉选择和上下文跳转共用入口，批次切换时一并清除旧提示和阅读位置。
    function selectRun(runId) {
        failure = ""
        selected = runId
        refresh()
        feed.positionViewAtBeginning()
    }
    function refresh() {
        // 新运行插入列表头时保持当前批次，切项目时不沿用任何旧快照。
        if (!runs.some(r => r.id === selected && r.project === project))
            selected = runs.find(r => r.project === project)?.id || ""
        const next = selected ? runtime.workflowGraphRunDetails(selected) : ({})
        record = next.project === project ? next : ({})
    }
    Component.onCompleted:{selected=initialRun;refresh()}
    onRunsChanged: if (runtime && runs) refresh()
    RowLayout {
        Layout.fillWidth: true
        Design.InterfaceLabel {Layout.fillWidth:true;text:Design.UiText.get(root.messages ? "运行消息" : "执行影响");font.pixelSize:Design.Theme.bodySize;font.weight:Font.Medium;color:Design.Theme.text}
        Design.DialogAction {text:Design.UiText.get("返回会话");quiet:true;onClicked:root.closed()}
    }
    Design.DialogSelect {
        visible:root.runs.length > 0
        Layout.fillWidth:true
        Accessible.name: Design.UiText.get("运行历史")
        model: root.runs.map(r => "v" + r.version + " · " + r.goal.split("\n")[0] + " · " + Qt.formatDateTime(new Date(r.createdAt),"MM-dd hh:mm"))
        currentIndex: root.runs.findIndex(r => r.id === root.selected)
        onActivated: i => root.selectRun(root.runs[i].id)
    }
    Design.InterfaceLabel {
        Layout.fillWidth:true;wrapMode:Text.Wrap;color:Design.Theme.secondary;font.pixelSize:Design.Theme.captionSize
        text:Design.UiText.get("按已发布的连线自动继续。普通询问不阻断执行，必要审批只等待依赖分支。")
    }
    Design.InterfaceLabel {
        readonly property var pending: (root.record.tokens || []).filter(t => t.state === 2)
        visible: root.record.state === 1 && pending.length > 0
        Layout.fillWidth:true;wrapMode:Text.Wrap;textFormat:Text.PlainText;color:Design.Theme.accent;font.pixelSize:Design.Theme.bodySize
        text:Design.UiText.get("局部等待") + " · " + pending.map(t =>
            root.record.graph.nodes.find(n => n.id === t.node)?.name || "").join(" · ")
    }
    Design.InterfaceLabel {
        Layout.fillWidth:true;visible:!!root.failure;text:root.failure
        textFormat:Text.PlainText;wrapMode:Text.Wrap;color:Design.Theme.danger;font.pixelSize:Design.Theme.bodySize
    }
    Design.WorkflowRunMessageFeed {
        id:feed
        Layout.fillWidth:true;Layout.fillHeight:true
        record:root.record
        taskLinks:root.messages
        onTaskRequested:(run,task)=>{
            // 从批次回到真实任务会话前，重新核对项目、任职和任务归属。
            if(!run || root.selected!==run || !task)return
            const details=root.runtime.workflowGraphTaskDetails(run,task)
            if(details.error || details.conversationError || !details.session || details.task?.project!==root.project){
                root.failure=details.error || details.conversationError || Design.UiText.get("原会话当前不可用")
                return
            }
            root.sessionRequested(details.session,task)
        }
    }
    Design.DialogAction {
        visible:!!root.record.id
        text:Design.UiText.get("查看运行")
        onClicked:root.runRequested(root.selected)
    }
}
