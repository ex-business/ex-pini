pragma ComponentBehavior: Bound
import QtQuick
import "WorkflowGraph.js" as Graph
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Design.ConversationReadingArea {
    id: root
    required property var controller
    property var items: []
    signal conversationRequested(string run, string requirement)
    signal nodeRequested(string release, var record)
    property var current: null
    property string failure: ""
    readerWidth: 476
    reading: !!current
    function choose(item) {
        if (item.graph !== 1) { nodeRequested(item.release,item); return }
        // 批次索引没有阅读授权。打开时重新检查任务、项目、员工和原始摘要。
        const result = controller.teamRuntime.workflowGraphTaskDetails(item.workflow,item.id)
        if (!result.document?.digest || result.document.id !== item.id || result.task?.project !== controller.currentProjectId || !result.task?.memberId) {
            current = null
            failure = result.error || "成果当前不可读"
            return
        }
        failure = ""
        // 先卸载上一份文档及附件预览，防止读取新任务时保留旧内容或授权状态。
        current = null
        current = {task:item.id,member:result.task.memberId,digest:result.document.digest,batch:item.workflow}
    }
    function reset() {
        current = null; failure = ""; expanded = false
        results.positionViewAtBeginning()
    }
    function refresh() {
        if (!visible)
            return;
        const versions = controller.teamRuntime.projectVersionBoard(controller.currentProjectId);
        const seen = new Set();
        const next = [];
        for (const version of versions) {
            for (const task of version.tasks || []) {
                if (task.document !== 1 || seen.has(task.id))
                    continue;
                seen.add(task.id);
                next.push(Object.assign({}, task, {
                    release: version.id,
                    versionName: version.name
                }));
            }
        }
        const people=new Map(controller.teamRuntime.employeeOverview(controller.currentProjectId,"").map(e=>[e.id,e]));
        const targets = Graph.deliveryTargets(controller.teamRuntime.data,controller.currentProjectId)
        const graphs=new Map(controller.teamRuntime.workflowGraphRuns(controller.currentProjectId).map(r=>[r.id,r]));
        // 图批次与旧交付版本的成果一起投影，原始文档仍在任务目录，点击后才读取正文。
        for(const task of controller.teamRuntime.data.tasks || []){
            if(task.project!==controller.currentProjectId || task.state!==4 || !task.result || !graphs.has(task.workflow) || seen.has(task.id))continue;
            const run=graphs.get(task.workflow);seen.add(task.id);
            const person=people.get(task.executionSnapshot?.member)
            next.push({id:task.id,title:person?.position && task.title?.endsWith("（"+person.position+"）") ? task.title.slice(0,-person.position.length-2) : task.title,
                       requirement:targets.get(task.workflow) || "",updatedAt:task.updatedAt,workflow:task.workflow,graph:1,
                       member:person?.name || "", role:person?.position || "",
                       versionName:Graph.headline(run.goal)+" · v"+run.version});
        }
        next.sort((a, b) => (b.updatedAt || "").localeCompare(a.updatedAt || ""));
        // 批次按最近交付排序，批次内按文件时间排序。并行交付交错时也只显示一次标题。
        const groups = new Map()
        for (const item of next) {
            const key = item.graph === 1 ? "run:" + item.workflow : "release:" + item.release
            if (!groups.has(key)) groups.set(key,[])
            const group = groups.get(key)
            item.firstInBatch = !group.length
            group.push(item)
        }
        const grouped = []
        groups.forEach(group => { for (const item of group) grouped.push(item) })
        if (current && !grouped.some(t=>t.id===current.task && t.workflow===current.batch)) current=null
        if (JSON.stringify(items)!==JSON.stringify(grouped)) items = grouped
    }
    onVisibleChanged: if (visible) refresh(); else reset()
    Component.onCompleted: refresh()
    Connections {
        target: root.controller
        function onWorkspaceChanged() {
            root.reset()
            root.refresh();
        }
    }
    Connections {
        target: root.controller.teamRuntime
        function onChanged() {
            root.refresh();
        }
    }
    ColumnLayout {
        anchors.fill: parent
        anchors.topMargin: 8
        anchors.bottomMargin: 8
        spacing: 16
        RowLayout {
            Layout.fillWidth: true; Layout.maximumWidth: 900; Layout.alignment: Qt.AlignHCenter
            spacing: 16
            Label { text: Design.UiText.get("团队交付"); font.pixelSize: 16; color: Design.Theme.text; font.weight: Font.Medium }
            Label { text: Design.UiText.format("%1 份成果",[root.items.length]); font.pixelSize: 12; color: Design.Theme.secondary }
            Item { Layout.fillWidth: true }
        }
        Label {
            visible: !!root.failure; Layout.fillWidth: true
            text: Design.UiText.error(root.failure); textFormat: Text.PlainText
            wrapMode: Text.Wrap; color: Design.Theme.warning
        }
        Design.WorkbenchEmptyState {
            visible: !root.items.length
            Layout.fillWidth: true; Layout.fillHeight: true
            heading: Design.UiText.get("暂无交付成果")
            description: Design.UiText.get("节点生成的文档和文件会保留在所属版本，可在这里查看。")
            actionText: ""
        }
        ListView {
            id: results
            visible: root.items.length > 0
            Layout.fillWidth: true; Layout.minimumWidth: 0; Layout.fillHeight: true
            Layout.maximumWidth: 900; Layout.alignment: Qt.AlignHCenter
            Layout.rightMargin: root.reading ? 24 : 0
            clip: true; spacing: 6
            model: root.items
            ScrollBar.vertical: ScrollBar {}
            delegate: ColumnLayout {
                id: row
                required property var modelData
                width: results.width; spacing: 6
                // 同一批次共用一个会话入口，避免每份文件都重复显示操作。
                RowLayout {
                    visible: row.modelData.firstInBatch
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    Label {
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        topPadding: 12; bottomPadding: 12
                        text: String(row.modelData.versionName || "").replace(/\s+/g," ")
                        textFormat: Text.PlainText; elide: Text.ElideRight
                        font.pixelSize: 14; font.weight: Font.Medium; color: Design.Theme.text
                    }
                    Design.DialogAction {
                        visible: !!row.modelData.requirement
                        text: Design.UiText.get("返回会话")
                        quiet: true
                        onClicked: root.conversationRequested(row.modelData.workflow,row.modelData.requirement)
                    }
                }
                Rectangle {
                    visible: row.modelData.firstInBatch
                    Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border
                }
                ItemDelegate {
                    id: item
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    implicitHeight: 70; padding: 12
                    highlighted: root.current?.task === row.modelData.id
                    Accessible.role: Accessible.Button
                    Accessible.name: [row.modelData.title,row.modelData.member].filter(Boolean).join(" · ")
                    background: Rectangle {
                        radius: Design.Theme.controlRadius; color: item.highlighted ? Design.Theme.selected : item.hovered ? Design.Theme.hover : "transparent"
                        border.color: item.visualFocus ? Design.Theme.accent : "transparent"
                    }
                    contentItem: RowLayout {
                        spacing: 14
                        Rectangle {
                            implicitHeight: 36; implicitWidth: 36; radius: Design.Theme.controlRadius
                            color: item.highlighted ? Design.Theme.background : Design.Theme.sidebar
                            Design.Icon { anchors.centerIn: parent; name:"file"; width:18; height:18 }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 4
                            Label {
                                Layout.fillWidth: true; Layout.minimumWidth: 0
                                text: String(row.modelData.title || "").replace(/\s+/g," ")
                                textFormat: Text.PlainText; elide: Text.ElideRight
                                font.pixelSize: 14; font.weight: Font.Medium; color: Design.Theme.text
                            }
                            Label {
                                Layout.fillWidth: true; Layout.minimumWidth: 0; visible: !!text
                                text: [row.modelData.member,row.modelData.role].filter(Boolean).join("  ·  ")
                                textFormat: Text.PlainText; elide: Text.ElideRight
                                font.pixelSize: 12; color: Design.Theme.secondary
                            }
                        }
                        Label {
                            visible: item.width > 390 && !!row.modelData.updatedAt
                            text: visible ? Qt.formatDateTime(new Date(row.modelData.updatedAt),"MM-dd hh:mm") : ""
                            font.pixelSize: 12; color: Design.Theme.secondary
                        }
                        Design.Icon { name: "right" }
                    }
                    onClicked: root.choose(row.modelData)
                }
            }
        }
    }
    reader: Loader {
        anchors.fill: parent
        active: !!root.current
        sourceComponent: Design.TaskDeliverableReader {
            id: document
            entry: root.current || ({})
            controller: root.controller
            deliveryBatch: entry.batch || ""
            inputReady: false
            canResize: root.canResize
            expanded: root.expanded
            onCloseRequested: root.current = null
            onResizeRequested: root.expanded = !root.expanded
            Timer {
                interval: 2000; repeat: true; running: document.visible
                onTriggered: if (!document.accessCurrent()) root.current = null
            }
        }
    }
}
