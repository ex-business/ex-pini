pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id: root
    required property var controller
    property var items: []
    signal nodeRequested(string release, var record)
    signal graphTaskRequested(string run,string task)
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
        const graphs=new Map(controller.teamRuntime.workflowGraphRuns(controller.currentProjectId).map(r=>[r.id,r]));
        // 图批次与旧交付版本的成果一起投影，原始文档仍在任务目录，点击后才读取正文。
        for(const task of controller.teamRuntime.data.tasks || []){
            if(task.project!==controller.currentProjectId || task.state!==4 || !task.result || !graphs.has(task.workflow) || seen.has(task.id))continue;
            const run=graphs.get(task.workflow);seen.add(task.id);
            next.push({id:task.id,title:task.title,updatedAt:task.updatedAt,workflow:task.workflow,graph:1,versionName:run.goal+" · v"+run.version});
        }
        next.sort((a, b) => (b.updatedAt || "").localeCompare(a.updatedAt || ""));
        items = next;
    }
    onVisibleChanged: if (visible)
        refresh()
    Connections {
        target: root.controller
        function onWorkspaceChanged() {
            root.refresh();
        }
    }
    Connections {
        target: root.controller.teamRuntime
        function onChanged() {
            root.refresh();
        }
    }
    spacing: 16
    Label {
        text: Design.UiText.get("成果")
        font.pixelSize: 18
        color: Design.Theme.text
        font.weight: Font.Medium
    }
    Design.WorkbenchEmptyState {
        visible: !root.items.length
        Layout.fillWidth: true
        heading: Design.UiText.get("暂无交付成果")
        description: Design.UiText.get("节点生成的文档和文件会保留在所属版本，可在这里查看。")
        actionText: ""
    }
    Repeater {
        model: root.items.slice(0, 200)
        delegate: Design.ProjectEntryCard {
            required property var modelData
            Layout.fillWidth: true
            implicitHeight: 64
            title: modelData.title
            detail: modelData.versionName || ""
            iconName: "file"
            onClicked: modelData.graph===1 ? root.graphTaskRequested(modelData.workflow,modelData.id) : root.nodeRequested(modelData.release, modelData)
        }
    }
    Label {
        visible: root.items.length > 200
        text: Design.UiText.get("显示最近200项，请在对应版本中查看完整成果。")
        color: Design.Theme.secondary
        font.pixelSize: 12
    }
}
