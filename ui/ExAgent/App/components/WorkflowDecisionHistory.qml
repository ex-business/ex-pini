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
    property string selected: ""
    property var record: ({})
    spacing: 12
    function refresh() {
        // 新运行插入列表头时保持当前批次，切项目时不沿用任何旧快照。
        if (!runs.some(r => r.id === selected && r.project === project))
            selected = runs.find(r => r.project === project)?.id || ""
        const next = selected ? runtime.workflowGraphRunDetails(selected) : ({})
        record = next.project === project ? next : ({})
    }
    Component.onCompleted:refresh()
    onRunsChanged: if (runtime && runs) refresh()
    RowLayout {
        Layout.fillWidth: true
        Label {Layout.fillWidth:true;text:Design.UiText.get("执行影响");font.pixelSize:14;font.weight:Font.Medium;color:Design.Theme.text}
        Design.DialogAction {text:Design.UiText.get("返回会话");quiet:true;onClicked:root.closed()}
    }
    Design.DialogSelect {
        visible:root.runs.length > 0
        Layout.fillWidth:true
        Accessible.name: Design.UiText.get("运行历史")
        model: root.runs.map(r => "v" + r.version + " · " + r.goal.split("\n")[0] + " · " + Qt.formatDateTime(new Date(r.createdAt),"MM-dd hh:mm"))
        currentIndex: root.runs.findIndex(r => r.id === root.selected)
        onActivated: i => {root.selected=root.runs[i].id;root.refresh();feed.positionViewAtBeginning()}
    }
    Label {
        Layout.fillWidth:true;wrapMode:Text.Wrap;color:Design.Theme.secondary;font.pixelSize:12
        text:Design.UiText.get("按已发布的连线自动继续。普通询问不阻断执行，必要审批只等待依赖分支。")
    }
    Label {
        readonly property var pending: (root.record.tokens || []).filter(t => t.state === 2)
        visible: root.record.state === 1 && pending.length > 0
        Layout.fillWidth:true;wrapMode:Text.Wrap;textFormat:Text.PlainText;color:Design.Theme.accent;font.pixelSize:13
        text:Design.UiText.get("局部等待") + " · " + pending.map(t =>
            root.record.graph.nodes.find(n => n.id === t.node)?.name || "").join(" · ")
    }
    Design.WorkflowRunMessageFeed {
        id:feed
        Layout.fillWidth:true;Layout.fillHeight:true
        record:root.record
        taskLinks:false
    }
    Design.DialogAction {
        visible:!!root.record.id
        text:Design.UiText.get("查看运行")
        onClicked:root.runRequested(root.selected)
    }
}
