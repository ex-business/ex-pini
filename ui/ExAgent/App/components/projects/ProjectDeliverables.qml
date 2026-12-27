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
    property string launchedRun: ""
    Design.EvidenceRunDialog {
        id: evidence
        runtime: root.controller.teamRuntime
        projectId: root.controller.currentProjectId
        onLaunched: run => { root.failure = ""; root.launchedRun = run }
    }
    readerWidth: 476
    reading: !!current
    function choose(item) {
        if (item.release || item.graph !== 1) { nodeRequested(item.release,item); return }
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
        current = {task:item.id,member:result.task.memberId,digest:result.document.digest,batch:item.workflow,sourceLabel:item.sourceLabel}
    }
    function reset() {
        current = null; failure = ""; expanded = false; launchedRun = ""
        results.positionViewAtBeginning()
    }
    function refresh() {
        if (!visible)
            return;
        const versions = controller.teamRuntime.projectVersionBoard(controller.currentProjectId);
        const seen = new Set();
        const next = [];
        const people=new Map(controller.teamRuntime.employeeOverview(controller.currentProjectId,"").map(e=>[e.id,e]));
        const runs = controller.teamRuntime.workflowGraphRuns(controller.currentProjectId)
        const targets = Graph.deliveryTargets(runs)
        const graphs=new Map(runs.map(r=>[r.id,r]));
        // 版本看板也可能收录图任务。保留旧阅读与批注入口，但由可信批次统一分组。
        const archived = new Map()
        for (const version of versions) {
            for (const task of version.tasks || []) {
                if (task.document !== 1 || seen.has(task.id))
                    continue;
                if (graphs.get(task.workflow)?.dispatchedTasks?.includes(task.id)) {
                    if (!archived.has(task.id)) archived.set(task.id,{release:version.id,phase:task.phase})
                    continue
                }
                seen.add(task.id);
                next.push(Object.assign({}, task, {
                    release: version.id,
                    versionName: version.name
                }));
            }
        }
        // 图批次与旧交付版本的成果一起投影，原始文档仍在任务目录，点击后才读取正文。
        for(const task of controller.teamRuntime.data.tasks || []){
            if(task.project!==controller.currentProjectId || task.state!==4 || !task.result || !graphs.get(task.workflow)?.dispatchedTasks?.includes(task.id) || seen.has(task.id))continue;
            const run=graphs.get(task.workflow);seen.add(task.id);
            const person=people.get(task.executionSnapshot?.member)
            const batch = Graph.batchLabel(run.id,run.requirementVersion,Design.UiText.format)
            const sourceLabel = (run.deliveryOutcome || run.state === 4 ? Design.UiText.get(Graph.runLabel(run))+" · " : "") + (run.sourceRun ? batch+" · "+Design.UiText.format("补证自 %1 · 批次 #%2",[run.sourceTitle,run.sourceRun.slice(0,8)]) : batch)
            const section = run.requirementId ? "req:"+run.requirementId : run.sourceIssue ? "missing" : "standalone"
            const archive = archived.get(task.id)
            next.push({id:task.id,release:archive?.release,phase:archive?.phase,title:person?.position && task.title?.endsWith("（"+person.position+"）") ? task.title.slice(0,-person.position.length-2) : task.title,
                       followup:!!run.sourceTask, canSupplement:!run.sourceIssue && !run.sourceLock && run.requirementVersion === run.latestRevision,
                       returnRun:run.rootRun || run.id,
                       requirement:targets.get(run.rootRun || task.workflow) || "",updatedAt:task.updatedAt,workflow:task.workflow,graph:1,
                       member:person?.name || "", role:person?.position || "",
                       section,sourceLabel,
                       versionName:run.requirementName || Graph.headline(run.goal),
                       origin:run.requirementId ? sourceLabel : Design.UiText.format("流程 v%1",[run.version])+" · "+sourceLabel});
        }
        next.sort((a, b) => (b.updatedAt || "").localeCompare(a.updatedAt || ""));
        // 同一需求的各次交付相邻显示，旧项目版本沿用原阅读入口。独立运行和来源异常排在最后。
        const sections = new Map()
        for (const item of next) {
            const key = item.section || "release:"+item.release
            if (!sections.has(key)) sections.set(key,new Map())
            const batches = sections.get(key)
            const batch = item.graph === 1 ? item.workflow : item.release
            if (!batches.has(batch)) batches.set(batch,[])
            const group = batches.get(batch)
            item.firstInBatch = !group.length
            group.push(item)
        }
        const grouped = []
        const order = [...sections.keys()].filter(k=>k !== "standalone" && k !== "missing")
        for (const key of order.concat(["standalone","missing"])) {
            const batches = sections.get(key)
            if (!batches) continue
            let first = true
            // 仅在同一分组内优先展示已验收批次，保留原任务与补证归属。
            const ordered = [...batches.values()]
            if (key === "standalone" || key.startsWith("req:"))
                ordered.sort((a,b) => Graph.compareRuns(graphs.get(a[0].workflow),graphs.get(b[0].workflow)))
            ordered.forEach(group => {
                if (first && key === "standalone") group[0].heading = Design.UiText.get("独立运行 · 未关联需求")
                if (first && key === "missing") group[0].heading = Design.UiText.get("需求记录不可用")
                first = false
                for (const item of group) grouped.push(item)
            })
        }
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
            Design.InterfaceLabel { text: Design.UiText.get("团队交付"); font.pixelSize: Design.Theme.pageTitleSize; color: Design.Theme.text; font.weight: Font.Medium }
            Design.InterfaceLabel { text: Design.UiText.format("%1 份成果",[root.items.length]); font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary }
            Item { Layout.fillWidth: true }
        }
        Design.InterfaceLabel {
            visible: !!root.failure; Layout.fillWidth: true
            text: Design.UiText.error(root.failure); textFormat: Text.PlainText
            wrapMode: Text.Wrap; color: Design.Theme.warning
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true; visible: !!root.launchedRun
            text: Design.UiText.format("补证已启动 · 批次 #%1",[root.launchedRun.slice(0,8)])
            color: Design.Theme.accent; font.pixelSize: Design.Theme.bodySize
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
            clip: true; spacing: 7
            model: root.items
            ScrollBar.vertical: ScrollBar {}
            delegate: ColumnLayout {
                id: row
                required property var modelData
                width: results.width; spacing: 7
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    visible: !!text; topPadding: 16
                    text: row.modelData.heading || ""
                    font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium; color: Design.Theme.text
                }
                // 同一批次共用一个会话入口，避免每份文件都重复显示操作。
                RowLayout {
                    visible: row.modelData.firstInBatch
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    ColumnLayout {
                        Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 2
                        Design.InterfaceLabel {
                            Layout.fillWidth: true; Layout.minimumWidth: 0
                            topPadding: 8
                            text: String(row.modelData.versionName || "").replace(/\s+/g," ")
                            textFormat: Text.PlainText; elide: Text.ElideRight
                            font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium; color: Design.Theme.text
                        }
                        Design.InterfaceLabel {
                            Layout.fillWidth: true; Layout.minimumWidth: 0
                            text: row.modelData.origin || ""; visible: !!text
                            textFormat: Text.PlainText; wrapMode: Text.Wrap
                            font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
                        }
                    }
                    Design.DialogAction {
                        visible: !!row.modelData.requirement
                        text: Design.UiText.get("返回会话")
                        quiet: true
                        onClicked: root.conversationRequested(row.modelData.returnRun,row.modelData.requirement)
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
                            Design.InterfaceLabel {
                                Layout.fillWidth: true; Layout.minimumWidth: 0
                                text: String(row.modelData.title || "").replace(/\s+/g," ")
                                textFormat: Text.PlainText; elide: Text.ElideRight
                                font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium; color: Design.Theme.text
                            }
                            Design.InterfaceLabel {
                                Layout.fillWidth: true; Layout.minimumWidth: 0; visible: !!text
                                text: [row.modelData.member,row.modelData.role].filter(Boolean).join("  ·  ")
                                textFormat: Text.PlainText; elide: Text.ElideRight
                                font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
                            }
                        }
                        Design.DialogAction {
                            visible: !!row.modelData.canSupplement && root.controller.teamRuntime.writable
                            text: Design.UiText.get("补证")
                            Accessible.name: text+" · "+row.modelData.title
                            quiet: true
                            onClicked: evidence.show(row.modelData)
                        }
                        Design.InterfaceLabel {
                            visible: item.width > 460 && !!row.modelData.updatedAt
                            text: visible ? Qt.formatDateTime(new Date(row.modelData.updatedAt),"MM-dd hh:mm") : ""
                            font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary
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
