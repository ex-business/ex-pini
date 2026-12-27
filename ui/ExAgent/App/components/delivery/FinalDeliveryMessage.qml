pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "AcceptancePresentation.js" as Presentation

// 需求流程按最后一轮验收归属，流程图按已确认的结论节点归属。绝不按时间猜测报告。
Pane {
    id: card
    required property var flow
    required property var delivery
    required property var openParticipation
    signal indexRequested(bool files)
    readonly property var batch: delivery.batch
    readonly property var task: flow.stages?.[3]
    readonly property bool graph: !!batch.id && batch.state === 4
    readonly property string key: delivery.identity + "/" + (batch.id || task?.id || "")
    property var source: ({})
    property string failure: ""
    visible: !!source.id
    padding: 12
    background: Rectangle {
        color: Design.Theme.background
        border.color: Design.Theme.border
        radius: Design.Theme.messageRadius
    }
    function resolve() {
        const d = delivery
        if (!d.observing || !d.requirementId || d.controller.currentProjectId !== d.projectId) return {}
        if (graph) {
            const row = d.rows.find(t => t.id === batch.deliveryTask && t.report === 1 && t.hasRun === 1)
            return {id: batch.id, task: row?.id || "", label: d.sourceLabel, note: d.phase}
        }
        if (!flow.sourcesCurrent || !task?.id || task.state !== 4 || flow.revision !== d.revision ||
                flow.acceptance?.[flow.acceptance.length-1]?.workflow !== task.workflow) return {}
        const request = d.runtime.humanParticipation(task.id)
        if (!request.id || request.kind !== 2 || request.flow !== flow.id || request.revision !== d.revision ||
                request.state === 4 || request.task !== task.id) return {}
        // 从未打开过的验收不预建会话。已有会话按冻结来源和原授权复核。
        const ctx = request.session ? d.runtime.participationContext(request.session) : request
        if (ctx.id !== request.id || ctx.state === 4 || (ctx.round && ctx.round !== flow.acceptance.length)) return {}
        return {id: request.id, task: task.id, session: request.session || "", digest: ctx.reportDigest || "",
                label: "v" + d.revision + " · " + Design.UiText.format("第 %1 轮",[flow.acceptance.length]),
                note: [ctx.employee, Presentation.status(ctx,k => Design.UiText.get(k))].filter(Boolean).join(" · ")}
    }
    function refresh() {
        const next = resolve()
        if (JSON.stringify(source) !== JSON.stringify(next)) source = next
    }
    onKeyChanged: { source = {}; failure = ""; Qt.callLater(refresh) }
    onFlowChanged: Qt.callLater(refresh)
    onBatchChanged: Qt.callLater(refresh)
    Component.onCompleted: Qt.callLater(refresh)
    Connections {
        target: card.delivery.controller
        function onSessionChanged() { card.source = {}; Qt.callLater(card.refresh) }
    }
    Connections {
        target: card.delivery
        function onObservingChanged() { card.source = {}; Qt.callLater(card.refresh) }
    }
    Timer {
        interval: 2000; repeat: true
        running: card.delivery.observing && card.flow.sourcesCurrent === true && !!card.task?.id
        onTriggered: card.refresh()
    }
    function inspect(files) {
        const shown = source
        failure = ""
        refresh()
        if (!source.id || shown.id !== source.id || shown.task !== source.task || shown.digest !== source.digest) {
            failure = "成果当前不可读"
            return
        }
        if (graph) {
            if (files || !source.task) indexRequested(files)
            else delivery.inspect(source.task,true)
            return
        }
        const result = openParticipation(source.task,{request: source.id, files, digest: source.digest})
        failure = result.error || (result.session ? "" : "原会话当前不可用")
    }
    contentItem: ColumnLayout {
        spacing: 4
        GridLayout {
            Layout.fillWidth: true
            columns: card.width < 480 ? 1 : 2
            ColumnLayout {
                Layout.fillWidth: true; Layout.minimumWidth: 0
                spacing: 3
                Design.InterfaceLabel {
                    Layout.fillWidth: true; elide: Text.ElideRight
                    text: Design.UiText.get("团队交付") + " · " + (card.source.label || "")
                    color: Design.Theme.text; font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium
                }
                Design.InterfaceLabel {
                    Layout.fillWidth: true; elide: Text.ElideRight; textFormat: Text.PlainText
                    text: card.source.note || ""
                    color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize
                }
            }
            RowLayout {
                spacing: 2
                Design.DialogAction {
                    quiet: true; text: Design.UiText.get(card.source.task ? "整体验收报告" : "任务成果")
                    onClicked: card.inspect(false)
                }
                Design.DialogAction {
                    quiet: true; text: Design.UiText.get("交付文件索引")
                    onClicked: card.inspect(true)
                }
            }
        }
        Design.InterfaceLabel {
            visible: !!text; Layout.fillWidth: true; wrapMode: Text.Wrap
            text: card.failure ? Design.UiText.error(card.failure) : ""; color: Design.Theme.warning
        }
    }
}
