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
    padding: root.general ? 0 : 16
    implicitHeight: body.implicitHeight + topPadding + bottomPadding
    background: Rectangle { radius: Design.Theme.controlRadius; color: root.general ? "transparent" : Design.Theme.selected }
    contentItem: ColumnLayout {
        id: body
        spacing: 8
        RowLayout {
            spacing: 8
            Image {source:Design.Theme.dark?"../assets/figma/human-participation-dark.svg":"../assets/figma/human-participation.svg";Layout.preferredWidth:20;Layout.preferredHeight:20;fillMode:Image.PreserveAspectFit}
            Label { Layout.fillWidth: true; text: Presentation.kind(root.request, key => Design.UiText.get(key)) + " · " + Design.UiText.get(root.request.title || ""); color: Design.Theme.accent; font.pixelSize: 13; font.weight: Font.DemiBold; wrapMode: Text.Wrap; textFormat: Text.PlainText }
            // 验收报告卡已有等待状态，提醒操作与标题同行，给窄窗的多行意见留出空间。
            Design.DialogAction {
                visible: root.compactTiming && root.canSchedule
                quiet: true
                text: Design.UiText.get("等待与提醒")
                onClicked: timing.open()
            }
        }
        Label {
            Layout.fillWidth: true
            text: [Presentation.status(root.request, key => Design.UiText.get(key)),
                   Presentation.reference(root.request), Presentation.version(root.request, key => Design.UiText.get(key))]
                  .filter(Boolean).join(" · ")
            color: root.stale ? Design.Theme.warning : Design.Theme.secondary
            font.pixelSize: 12; wrapMode: Text.Wrap
        }
        Label { Layout.fillWidth: true; text: Design.UiText.get(root.request.question || ""); color: Design.Theme.text; font.pixelSize: 13; wrapMode: Text.Wrap; textFormat: Text.PlainText }
        Label { Layout.fillWidth:true; visible:root.stale ? !root.showResult : root.general && [0,5].includes(root.request.state); text:Design.UiText.get(root.stale ? "旧意见已保留，未应用到当前版本。" : root.request.kind === 5 && !!root.sessionId && [0,5].includes(root.request.state) ? "选择只填入草稿，也可以直接输入意见。" : "此询问不阻断其他工作，答复只关联本事项。"); color:Design.Theme.secondary;font.pixelSize:12;wrapMode:Text.Wrap }
        Flow {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            visible: root.request.kind === 5 && !!root.sessionId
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
        Label { Layout.fillWidth: true; visible: root.showResult; text: root.latestReply.result || ""; color: Design.Theme.text; font.pixelSize: 13; wrapMode: Text.Wrap; textFormat: Text.PlainText }
        Design.DialogAction {visible:!root.compactTiming && root.canSchedule;quiet:true;text:Design.UiText.get("等待与提醒");onClicked:timing.open()}
        Design.DialogAction { visible: root.actionable; text: Design.UiText.get("在会话中参与"); onClicked: root.participateRequested() }
    }
    Design.ParticipationTimingDialog {id:timing;runtime:root.runtime;request:root.request}
}
