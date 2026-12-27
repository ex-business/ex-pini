pragma ComponentBehavior: Bound
import QtQuick
import "WorkflowGraph.js" as Graph
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 按任务分页，不把同名文件合并。每个文件始终带着原批次、任务和内容摘要。
Pane {
    id: panel
    required property var delivery
    required property bool filesOnly
    signal closeRequested()
    property var items: []
    property var preview: null
    property string failure: ""
    property int offset: 0
    readonly property var reports: delivery.rows.filter(t => t.report === 1 && t.hasRun === 1)
    padding: 16
    background: Rectangle { color: Design.Theme.sidebar }
    property string accessKey: ""
    // 两个入口共用阅读区域。切换时同步清空旧列表，避免新模式误用上一份文件参数。
    function resetIndex() {
        preview = null
        failure = ""
        items = []
        offset = 0
        accessKey = ""
        Qt.callLater(refresh)
    }
    onFilesOnlyChanged: resetIndex()
    onReportsChanged: resetIndex()
    // 全屏通知遮挡时暂停读取，返回前同步核对索引和预览，避免展示撤权前的快照。
    readonly property bool activeReader: visible && !!delivery && delivery.observing
    onActiveReaderChanged: if (activeReader) refresh(false)
    function refresh(checkOnly) {
        if (!activeReader) return
        const d = delivery
        // 已到达终审的文件可在确认前和暂缓后查阅。逐任务和逐文件授权仍由原有入口复核。
        if (!d.observing || d.controller.currentProjectId !== d.projectId ||
                (d.batch.state !== 4 && !(filesOnly && d.batch.deliveryTask && (d.gates.length || d.batch.deliveryOutcome)))) {
            closeRequested()
            return
        }
        // 空闲时只复核当页员工的成果权限，授权集合未变化就不加载会话、正文和批注。
        const page = reports.slice(offset,offset + Graph.reportWindow).filter(row =>
            d.runtime.employeeDocumentVersions(row.member,row.id).some(v => v.id === row.id))
        const key = JSON.stringify(page.map(row => row.id))
        if (checkOnly && accessKey === key) return
        accessKey = key
        const list = []
        for (const row of page) {
            const item = d.runtime.workflowGraphTaskDetails(d.batch.id,row.id)
            const doc = item.document
            if (!doc?.digest || doc.id !== row.id || item.task?.memberId !== row.member ||
                    item.task.project !== d.projectId) continue
            if (!filesOnly) {
                list.push({task:row.id,title:row.title,employee:d.name(row),digest:doc.digest})
                continue
            }
            for (const file of doc.outputs?.items || [])
                list.push({task:row.id,group:row.title+" · #"+row.id.slice(0,8),caption:file.title,digest:doc.digest,file:file.file,sha256:file.sha256})
        }
        if (JSON.stringify(items) !== JSON.stringify(list)) {
            preview = null
            items = list
        }
    }
    Component.onCompleted: if (activeReader && !accessKey) refresh(false)
    onOffsetChanged: { failure = ""; preview = null; items = []; Qt.callLater(refresh) }
    Timer { interval: 2000; repeat: true; running: panel.activeReader; onTriggered: panel.refresh(true) }
    contentItem: ColumnLayout {
        RowLayout {
            visible: !panel.filesOnly
            Layout.fillWidth: true
            Label {
                Layout.fillWidth: true; elide: Text.ElideRight
                text: Design.UiText.get(panel.filesOnly ? "交付文件索引" : "任务成果") + " · " + panel.delivery.sourceLabel
                color: Design.Theme.text; font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium
            }
            Design.IconButton { iconName: "close"; tooltip: Design.UiText.get("关闭文件面板"); onClicked: panel.closeRequested() }
        }
        Design.DialogSelect {
            id: taskRange
            visible: !panel.preview && panel.reports.length > Graph.reportWindow
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            model: Graph.reportRanges(panel.reports.length, Design.UiText.get("任务成果"))
            currentIndex: Math.floor(panel.offset / Graph.reportWindow)
            onActivated: index => panel.offset = index * Graph.reportWindow
            onModelChanged: Qt.callLater(() => {
                taskRange.currentIndex = Qt.binding(() => Math.floor(panel.offset / Graph.reportWindow))
            })
        }
        Label {
            visible: !!text; Layout.fillWidth: true; wrapMode: Text.Wrap
            text: panel.failure || (!panel.items.length ? Design.UiText.get(panel.filesOnly ? "此节点尚无交付文件" : "暂无交付成果") : "")
            color: panel.failure ? Design.Theme.warning : Design.Theme.secondary
        }
        ListView {
            id: files
            visible: !panel.filesOnly
            Layout.fillWidth: true; Layout.fillHeight: true
            clip: true
            model: panel.filesOnly ? [] : panel.items
            ScrollBar.vertical: ScrollBar {}
            delegate: Design.ConversationRelatedItem {
                required property var modelData
                width: files.width
                text: modelData.title
                caption: modelData.employee + " · #" + modelData.task.slice(0,8)
                onClicked: panel.delivery.inspect(modelData.task,true)
            }
        }
        Design.DeliveryFilePicker {
            visible: panel.filesOnly
            Layout.fillWidth: true; Layout.fillHeight: true
            controller: panel.delivery.controller
            closable: true
            canReturn: true
            title: Design.UiText.get("交付文件索引") + " · " + panel.delivery.sourceLabel
            onCloseRequested: panel.closeRequested()
            scope: panel.delivery.batch.id + "/" + panel.offset
            files: panel.filesOnly ? panel.items : []
            target: panel.preview
            onRequested: f => {
                const d = panel.delivery
                panel.preview = null
                if (!f) { panel.failure = ""; return }
                const verified = d.runtime.verifiedDeliveryFile(d.batch.id,f.task,f.task,f.digest,f.file,f.sha256)
                panel.failure = verified.file ? "" : Design.UiText.get("文件已变化或不可读取，请重新打开成果。")
                if (verified.file) panel.preview = Object.assign({}, verified, {threadArtifact: f.task})
            }
        }
    }
}
