pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 主会话、流程和团队执行页共用同一份核对快照。弹窗期间不跟随选中批次切换。
Design.WorkbenchDialog {
    id: panel
    required property var runtime
    signal inspectRequested(string task, string binding)
    enum Decision { Unavailable = 0, RetryTask = 1, ContinueResult = 2, StopBatch = 3, ApprovePlan = 4 }
    property var preview: ({})
    property int confirming: GraphRecoveryDialog.Unavailable
    property string failure: ""
    readonly property bool stopping: confirming === GraphRecoveryDialog.StopBatch
    readonly property bool retrying: confirming === GraphRecoveryDialog.RetryTask
    readonly property bool proposing: preview.mode === GraphRecoveryDialog.ApprovePlan
    readonly property bool continuing: preview.mode === GraphRecoveryDialog.ContinueResult
    readonly property string issue: failure || preview.error || preview.reason || ""

    function begin(id, task, dispatch) {
        failure = ""
        confirming = GraphRecoveryDialog.Unavailable
        preview = runtime.graphRecovery(id, task || "")
        if (dispatch && preview.dispatch !== dispatch)
            preview = {error: "执行状态已变化，请重新核对。"}
        open()
    }
    function apply(decision) {
        if (runtime.resolveGraphRecovery(preview.id, decision, preview.stamp, preview.task || "")) {
            close()
            return
        }
        confirming = GraphRecoveryDialog.Unavailable
        failure = runtime.error || "执行状态已变化，请重新核对。"
    }

    parent: Overlay.overlay
    centered: true
    modal: true
    preferredHeight: 330
    width: Math.min(500, parent ? parent.width - 32 : 500)
    title: stopping ? "确认终止" : retrying ? "确认重试" : proposing ? "核对新方案" : "核对执行"
    contentItem: ScrollView {
        id: body
        contentWidth: availableWidth
        ColumnLayout {
            width: body.availableWidth
            spacing: 8
            Label {
                visible: !!panel.preview.title
                Layout.fillWidth: true
                text: panel.preview.title || ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.weight: Font.Medium
                font.pixelSize: Design.Theme.bodySize
            }
            Label {
                visible: !!panel.preview.dispatch
                Layout.fillWidth: true
                text: Design.UiText.format("批次 #%1 · 派发 #%2",
                    [(panel.preview.id || "").slice(0,8), (panel.preview.dispatch || "").slice(0,8)])
                      + (panel.preview.checkpointBudget === undefined ? "" :
                         "\n" + Design.UiText.format("待核对 %1 项 · 当前任务剩余恢复记录额度 %2 次",
                           [panel.preview.remaining, panel.preview.checkpointBudget]))
                color: Design.Theme.secondary
                font.pixelSize: Design.Theme.captionSize
                wrapMode: Text.Wrap
            }
            Label {
                Layout.fillWidth: true
                visible: !!panel.preview.engine
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Design.Theme.secondary
                font.pixelSize: Design.Theme.captionSize
                text: {
                    const e = panel.preview.engine
                    if (!e) return ""
                    const reason = ["", "握手超时", "连接中断", "模型限流", "服务繁忙"][e.cause]
                    const progress = panel.preview.lastProgress
                    return [reason, Design.UiText.format("握手重连 %1/1", [e.retries]),
                        progress ? Design.UiText.format("末次消息 %1", [Qt.formatDateTime(new Date(progress), "MM-dd HH:mm:ss")]) : "",
                        panel.preview.observedTools === 1 ? Design.UiText.get("有工具操作，需核对副作用") : ""].filter(Boolean).join(" · ")
                }
            }
            Label {
                Layout.fillWidth: true
                Layout.topMargin: 6
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                text: panel.stopping ? Design.UiText.get("终止后不再派发后续任务，已完成的成果将保留。") :
                      panel.retrying ? Design.UiText.get("请先确认原执行已停止，并核对已写文件和外部操作。重试可能重复执行，无法确认时请暂缓。") :
                      panel.issue ? Design.UiText.error(panel.issue) :
                      panel.proposing ? Design.UiText.format("两轮整改后仍未通过。采用新方案后，将返回「%1」整改，再由原审核岗位复审。", [panel.preview.destination]) :
                      panel.preview.unsent ? Design.UiText.get("已核实原回合未发送。可在原批次重试，已完成的任务将保留。") :
                      Design.UiText.get(panel.continuing ? "已收到成功回执，继续时将沿用原结果。" :
                                            "回执不确定，请先核对原执行。已完成的任务不会重跑。")
            }
            Label {
                visible: !!panel.confirming
                Layout.fillWidth: true
                text: Design.UiText.get(panel.stopping ? "已经发生的外部操作无法撤回。" :
                      panel.proposing ? "确认只适用于当前方案，原权限、验收标准和最终签收保持不变。" :
                      panel.preview.remaining > 1 ? "仅重排当前任务，其他待核对项处理后才继续执行。" :
                                                   "确认后仅重试当前任务，保留原执行记录。")
                color: Design.Theme.secondary
                wrapMode: Text.Wrap
            }
            Design.DialogAction {
                visible: !panel.confirming && !!panel.preview.task
                text: Design.UiText.get(panel.proposing ? "查看方案全文" : "查看原执行")
                quiet: true
                leftPadding: 0
                palette.windowText: Design.Theme.accent
                onClicked: {
                    panel.close()
                    panel.inspectRequested(panel.preview.task,panel.preview.binding)
                }
            }
        }
    }
    footer: RowLayout {
        spacing: Design.Theme.dialogButtonGap
        Item { implicitWidth: Design.Theme.dialogPadding - parent.spacing }
        Design.DialogAction {
            visible: !panel.confirming && !panel.failure && !!panel.preview.stamp && panel.runtime.writable
            quiet: true
            destructive: true
            text: Design.UiText.get("终止本批")
            onClicked: panel.confirming = GraphRecoveryDialog.StopBatch
        }
        Item { Layout.fillWidth: true }
        Design.DialogAction {
            Layout.topMargin: Design.Theme.dialogFooterPadding
            Layout.bottomMargin: Design.Theme.dialogFooterPadding
            text: Design.UiText.get(panel.confirming ? "取消" : "返回")
            quiet: true
            onClicked: panel.confirming ? panel.confirming = GraphRecoveryDialog.Unavailable : panel.close()
        }
        Design.DialogAction {
            visible: panel.stopping || (!panel.issue && !!panel.preview.mode)
            text: Design.UiText.get(panel.stopping ? "确认终止" : panel.retrying ? "确认重试" :
                                     panel.proposing ? (panel.confirming ? "确认并整改" : "采用方案") :
                                     panel.continuing ? "沿用结果继续" : "重试此任务")
            primary: true
            destructive: panel.stopping
            onClicked: {
                if (!panel.confirming && !panel.continuing)
                    panel.confirming = panel.preview.mode
                else
                    panel.apply(panel.confirming || panel.preview.mode)
            }
        }
        Item { implicitWidth: Design.Theme.dialogPadding - parent.spacing }
    }
}
