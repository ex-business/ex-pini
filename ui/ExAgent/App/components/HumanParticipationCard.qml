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
    signal participateRequested()
    padding: 16
    implicitHeight: body.implicitHeight + 32
    background: Rectangle { radius: 6; color: Design.Theme.selected }
    contentItem: ColumnLayout {
        id: body
        spacing: 8
        RowLayout {
            spacing: 8
            Design.Icon { name: "team"; color: Design.Theme.accent; Layout.preferredWidth: 16; Layout.preferredHeight: 16 }
            Label { Layout.fillWidth: true; text: Design.UiText.get("人工参与") + " · " + Design.UiText.get(root.request.title || ""); color: Design.Theme.accent; font.pixelSize: 13; font.weight: Font.DemiBold; wrapMode: Text.Wrap; textFormat: Text.PlainText }
        }
        Label { Layout.fillWidth: true; text: Design.UiText.get(root.request.question || ""); color: Design.Theme.text; font.pixelSize: 13; wrapMode: Text.Wrap; textFormat: Text.PlainText }
        Label { Layout.fillWidth: true; text: Design.UiText.get(["等待你的意见","意见已收到","AI 正在处理","已处理","原版本已失效","处理未完成"][root.request.state || 0]); color: Design.Theme.secondary; font.pixelSize: 12; wrapMode: Text.Wrap }
        Label { Layout.fillWidth: true; visible: !!text; text: root.request.replies?.[root.request.replies.length-1]?.result || ""; color: Design.Theme.text; font.pixelSize: 13; wrapMode: Text.Wrap; textFormat: Text.PlainText }
        Design.DialogAction {visible:!!root.runtime && ![3,4].includes(root.request.state);quiet:true;text:Design.UiText.get("等待与提醒");onClicked:timing.open()}
        Design.DialogAction { visible: root.actionable; text: Design.UiText.get("在会话中参与"); onClicked: root.participateRequested() }
    }
    Design.ParticipationTimingDialog {id:timing;runtime:root.runtime;request:root.request}
}
