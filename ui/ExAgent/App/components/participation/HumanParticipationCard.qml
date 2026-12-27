pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "ParticipationPresentation.js" as Presentation

Pane {
    id: root
    required property var request
    property var runtime:null
    property bool actionable: false
    property bool acceptanceSummary: false
    readonly property bool canSchedule: !!runtime && ![3,4].includes(request.state)
    readonly property bool compactTiming: (acceptanceSummary || general) && width >= 400
    property string sessionId: ""
    signal participateRequested()
    signal replyPrepared()
    readonly property var latestReply: request.replies?.[request.replies.length-1] || ({})
    // 验收返工未明确任务时，宿主会在回复后追加范围提示，不能随常规摘要一起折叠。
    readonly property bool showResult: !!latestReply.result && (!sessionId || latestReply.state !== 3
        || (request.kind === 2 && request.state === 0 && latestReply.decision === 2))
    readonly property bool stale: request.state === 4
    readonly property bool general: request.kind >= 4
    // 失效请求只能回看，不再用待办颜色或直接指令引导用户操作。
    readonly property bool archivedPrompt: stale && !!sessionId
    readonly property string promptKey: request.id || ""
    padding: archivedPrompt ? 14 : root.general ? 0 : 10
    clip: originalMotion.running
    Design.DisclosureHeight on implicitHeight { id: originalMotion; manual: true }
    implicitHeight: body.implicitHeight + topPadding + bottomPadding
    background: Rectangle { radius: Design.Theme.controlRadius; color: root.archivedPrompt ? Design.Theme.sidebar : root.general || !root.actionable ? "transparent" : Qt.alpha(Design.Theme.accent, 0.07) }
    contentItem: ColumnLayout {
        id: body
        spacing: 8
        RowLayout {
            spacing: 8
            Design.Icon { name: root.archivedPrompt ? "history" : "participation"; color: root.archivedPrompt ? Design.Theme.secondary : Design.Theme.accent; Layout.preferredWidth: 20; Layout.preferredHeight: 20 }
            Design.InterfaceLabel { Layout.fillWidth: true; text: (root.archivedPrompt && root.request.title ? "" : Presentation.kind(root.request, key => Design.UiText.get(key)) + " · ") + Design.UiText.get(root.request.title || ""); color: root.archivedPrompt ? Design.Theme.text : Design.Theme.accent; font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium; wrapMode: Text.Wrap; textFormat: Text.PlainText }
            Design.DialogAction {
                id: original
                onPressedChanged: if (!pressed) originalMotion.arm()
                visible: root.archivedPrompt && !!root.request.question
                quiet: true
                checkable: true
                text: Design.UiText.get(checked ? "收起" : "查看原文")
                Connections {
                    target: root
                    function onPromptKeyChanged() { original.checked = false }
                }
            }
            // 验收报告卡已有等待状态，提醒操作与标题同行，给窄窗的多行意见留出空间。
            Design.DialogAction {
                visible: root.compactTiming && root.canSchedule
                quiet: true
                text: Design.UiText.get("等待与提醒")
                onClicked: timing.open()
            }
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true
            text: [Presentation.status(root.request, key => Design.UiText.get(key)),
                   Presentation.reference(root.request), Presentation.version(root.request, key => Design.UiText.get(key))]
                  .filter(Boolean).join(" · ")
            color: root.stale ? Design.Theme.warning : Design.Theme.secondary
            font.pixelSize: Design.Theme.captionSize; wrapMode: Text.Wrap
        }
        Design.InterfaceLabel { id: originalQuestion; Layout.fillWidth: true; visible: !root.archivedPrompt || original.checked; text: Design.UiText.get(root.request.question || ""); color: Design.Theme.text; font.pixelSize: Design.Theme.bodySize; wrapMode: Text.Wrap; textFormat: Text.PlainText }
        Design.InterfaceLabel { Layout.fillWidth:true; visible:root.stale ? !root.showResult : root.general && [0,5].includes(root.request.state); text:Design.UiText.get(root.stale ? "旧意见已保留，未应用到当前版本。" : root.request.kind === 5 && !!root.sessionId && [0,5].includes(root.request.state) ? "选择只填入草稿，也可以直接输入意见。" : "此询问不阻断其他工作，答复只关联本事项。"); color:Design.Theme.secondary;font.pixelSize:Design.Theme.captionSize;wrapMode:Text.Wrap }
        Flow {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            visible: root.request.kind === 5 && !!root.sessionId && (!root.archivedPrompt || original.checked)
            spacing: 8
            // 候选不是默认决策，采用同等强调的按钮，窄栏按可用宽度换行。
            Repeater {
                model: root.request.kind === 5 && !!root.sessionId ? root.request.options || [] : []
                delegate: Design.DialogAction {
                    id: choice
                    required property string modelData
                    required property int index
                    // 独立测量原文，避免继承按钮的默认标题宽度把长选项压成竖排。
                    TextMetrics { id: measure; font: choice.font; text: choice.modelData }
                    width: Math.min(body.width, Math.max(52, Math.ceil(measure.advanceWidth) + leftPadding + rightPadding))
                    height: Math.max(Design.Theme.dialogButtonHeight, captionText.implicitHeight + topPadding + bottomPadding)
                    // 选项来自请求原文，保留 & 及 OK 等字面值，避免按钮文案与实际填入的意见不同。
                    Accessible.name: modelData
                    ToolTip.visible: false
                    contentItem: Text {
                        id: captionText
                        text: choice.modelData
                        textFormat: Text.PlainText
                        font: choice.font
                        wrapMode: Text.Wrap
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        color: choice.enabled ? choice.palette.windowText : choice.palette.placeholderText
                    }
                    enabled: [0,5].includes(root.request.state) && !!root.runtime
                    onClicked: {
                        if (root.runtime.prepareParticipationChoice(root.sessionId,root.request.id,index))
                            root.replyPrepared()
                    }
                }
            }
        }
        // 成功答复已在原聊天正文中展示，员工列表和异常提示仍保留处理结果。
        Design.InterfaceLabel { Layout.fillWidth: true; visible: root.showResult; text: root.latestReply.result || ""; color: Design.Theme.text; font.pixelSize: Design.Theme.bodySize; wrapMode: Text.Wrap; textFormat: Text.PlainText }
        Design.DialogAction {visible:!root.compactTiming && root.canSchedule;quiet:true;text:Design.UiText.get("等待与提醒");onClicked:timing.open()}
        Design.InterfaceLabel {
            Layout.fillWidth: true
            visible: !!root.sessionId && !root.general && !!text
            text: [root.request.subject,root.request.basis].filter(Boolean).join(" · ")
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font.pixelSize: root.archivedPrompt ? Design.Theme.captionSize : Design.Theme.bodySize
            color: root.archivedPrompt ? Design.Theme.secondary : Design.Theme.text
        }
        // 保留原输入框与草稿，只有第二次显式确认能提交冻结的审批对象。
        ColumnLayout {
            id: decisionBar
            visible: !!root.sessionId && !root.general && (!!receipt || [0,5].includes(root.request.state))
            Layout.fillWidth: true
            spacing: 6
            property var pending: null
            property string failure: ""
            readonly property var receipt: root.request.receipt
            readonly property bool graph: root.request.kind === 3
            readonly property var targets: root.latestReply.targets || []
            readonly property bool rework: !graph && root.latestReply.state === 3 && root.latestReply.decision === 2
            readonly property string scope: targets.map(id => {
                const item = (root.request.deliveries || []).find(d => d.id === id)
                return (item?.title || "") + " #" + id.slice(0,8)
            }).join("、")
            readonly property string key: [root.sessionId,root.request.id,root.request.revision,root.request.source,
                root.request.state,root.latestReply.message].join("/")
            onKeyChanged: { pending = null; failure = "" }
            function choose(value) {
                failure = ""
                pending = { key, value, session: root.sessionId, id: root.request.id, source: root.request.source,
                            revision: root.request.revision, message: root.latestReply.message || "" }
            }
            function submit() {
                const p = pending
                pending = null
                if (!p || p.key !== key) return
                if (!root.runtime.confirmParticipation(p.session,p.id,p.source,p.revision,p.message,p.value))
                    failure = Design.UiText.error(root.runtime.error || "审批事项已变化或不可处理，请重新核对。")
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                color: decisionBar.failure ? Design.Theme.danger : Design.Theme.text
                font.pixelSize: Design.Theme.bodySize
                text: {
                    const d = decisionBar
                    if (d.receipt) return [Design.UiText.get(d.receipt.decision === 1 ? "已批准" : d.graph ? "已拒绝并停止" : "已退回修改"),
                        Design.UiText.get("本机用户"), Qt.formatDateTime(new Date(d.receipt.at),"yyyy-MM-dd hh:mm:ss"),
                        d.receipt.decision === 2 ? d.scope : ""].filter(Boolean).join(" · ")
                    if (d.failure) return d.failure
                    if (d.pending?.value === 1) return Design.UiText.get(d.graph ? "批准后继续此节点。" :
                        root.request.kind === 1 ? "通过后生成任务，实施仍需确认。" : "批准后完成需求验收，不会发布。")
                    if (d.pending?.value === 2) return d.graph ? Design.UiText.get("拒绝将停止整个流程及其他分支。") :
                        [Design.UiText.get("退回修改"), d.scope || root.request.title, root.latestReply.text].join(" · ")
                    if (d.rework && root.request.kind === 2 && !d.targets.length)
                        return Design.UiText.get("请指出需要返工的原任务；其余已通过任务继续保留。")
                    return Design.UiText.get("回复仅提供意见，批准或退回需单独确认。")
                }
            }
            Flow {
                Layout.fillWidth: true
                visible: !decisionBar.receipt
                enabled: !!root.runtime && root.runtime.writable
                spacing: 8
                Design.DialogAction {
                    visible: !decisionBar.pending && root.actionable
                    text: Design.UiText.get("提出修改")
                    onClicked: root.participateRequested()
                }
                Design.DialogAction {
                    visible: !decisionBar.pending && (decisionBar.graph || (decisionBar.rework &&
                        (root.request.kind === 1 || decisionBar.targets.length > 0)))
                    text: Design.UiText.get(decisionBar.graph ? "拒绝并停止" : "退回修改")
                    onClicked: decisionBar.choose(2)
                }
                Design.DialogAction {
                    visible: !decisionBar.pending
                    primary: true
                    text: Design.UiText.get(decisionBar.graph ? "批准继续" : root.request.kind === 1 ? "通过评审" : "批准交付")
                    onClicked: decisionBar.choose(1)
                }
                Design.DialogAction {
                    visible: !!decisionBar.pending
                    text: Design.UiText.get("取消")
                    onClicked: decisionBar.pending = null
                }
                Design.DialogAction {
                    visible: !!decisionBar.pending
                    primary: true
                    text: Design.UiText.get(decisionBar.pending?.value === 1 ? "确认批准" : decisionBar.graph ? "确认停止" : "确认退回")
                    onClicked: decisionBar.submit()
                }
            }
        }
        Design.DialogAction { visible: root.actionable && (root.general || !root.sessionId); text: Design.UiText.get("在会话中参与"); onClicked: root.participateRequested() }
    }
    Design.ParticipationTimingDialog {id:timing;runtime:root.runtime;request:root.request}
}
