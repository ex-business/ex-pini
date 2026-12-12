pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Pane {
    id: root
    required property var request
    property var runtime:null
    property bool actionable: false
    property bool acceptanceSummary: false
    readonly property bool canSchedule: !!runtime && ![3,4].includes(request.state)
    readonly property bool compactTiming: acceptanceSummary && width >= 400
    property string sessionId: ""
    signal participateRequested()
    padding: 16
    implicitHeight: body.implicitHeight + 32
    background: Rectangle { radius: 6; color: Design.Theme.selected }
    contentItem: ColumnLayout {
        id: body
        spacing: 8
        RowLayout {
            spacing: 8
            Image {source:Design.Theme.dark?"../assets/figma/human-participation-dark.svg":"../assets/figma/human-participation.svg";Layout.preferredWidth:20;Layout.preferredHeight:20;fillMode:Image.PreserveAspectFit}
            Label { Layout.fillWidth: true; text: Design.UiText.get(root.request.kind===4?"补充信息":root.request.kind===5?"选择请求":"人工参与") + " · " + Design.UiText.get(root.request.title || ""); color: Design.Theme.accent; font.pixelSize: 13; font.weight: Font.DemiBold; wrapMode: Text.Wrap; textFormat: Text.PlainText }
            // 验收报告卡已有等待状态，提醒操作与标题同行，给窄窗的多行意见留出空间。
            Design.DialogAction {
                visible: root.compactTiming && root.canSchedule
                quiet: true
                text: Design.UiText.get("等待与提醒")
                onClicked: timing.open()
            }
        }
        Label { Layout.fillWidth: true; text: Design.UiText.get(root.request.question || ""); color: Design.Theme.text; font.pixelSize: 13; wrapMode: Text.Wrap; textFormat: Text.PlainText }
        Label { Layout.fillWidth:true; visible:root.request.kind>=4; text:Design.UiText.get("未回复不代表已选择；其他工作继续。意见只关联当前请求。"); color:Design.Theme.secondary;font.pixelSize:12;wrapMode:Text.Wrap }
        Repeater {
            model: root.request.kind===5 ? root.request.options || [] : []
            delegate: Design.DialogAction {
                required property string modelData
                required property int index
                Layout.fillWidth:true
                text:modelData
                enabled:!!root.sessionId && [0,5].includes(root.request.state) && !!root.runtime
                onClicked:root.runtime.prepareParticipationChoice(root.sessionId,root.request.id,index)
            }
        }
        Label { Layout.fillWidth: true; visible: !root.acceptanceSummary || root.request.state !== 0; text: Design.UiText.get(["等待你的意见","意见已收到","AI 正在处理","已处理","原版本已失效","处理未完成"][root.request.state || 0]); color: Design.Theme.secondary; font.pixelSize: 12; wrapMode: Text.Wrap }
        Label { Layout.fillWidth: true; visible: !!text; text: root.request.replies?.[root.request.replies.length-1]?.result || ""; color: Design.Theme.text; font.pixelSize: 13; wrapMode: Text.Wrap; textFormat: Text.PlainText }
        Design.DialogAction {visible:!root.compactTiming && root.canSchedule;quiet:true;text:Design.UiText.get("等待与提醒");onClicked:timing.open()}
        Design.DialogAction { visible: root.actionable; text: Design.UiText.get("在会话中参与"); onClicked: root.participateRequested() }
    }
    Design.ParticipationTimingDialog {id:timing;runtime:root.runtime;request:root.request}
}
