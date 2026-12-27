pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "ParticipationPresentation.js" as Presentation

// 在原会话内解释请求影响，不根据状态推断任何其他任务已经执行。
ColumnLayout {
    id: root
    required property var request
    spacing: 8
    Design.InterfaceLabel {
        Layout.fillWidth: true
        text: Presentation.status(root.request, key => Design.UiText.get(key)) + " · " + Presentation.reference(root.request)
        color: root.request.state === 4 ? Design.Theme.warning : Design.Theme.accent
        font.pixelSize: Design.Theme.bodySize
        wrapMode: Text.Wrap
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        text: Presentation.version(root.request, key => Design.UiText.get(key))
        color: Design.Theme.secondary
        font.pixelSize: Design.Theme.captionSize
        wrapMode: Text.Wrap
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        visible: root.request.state !== 3
        text: Design.UiText.get(root.request.state === 4 ? "旧意见已保留，未应用到当前版本。"
              : root.request.kind >= 4 ? "此询问不阻断其他工作，答复只关联本事项。"
              : "仅相关步骤等待确认，无依赖的工作可以继续。")
        color: Design.Theme.text
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
    }
    Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        text: Design.UiText.get("已读不等于处理，未回复不视为批准。")
        color: Design.Theme.secondary
        font.pixelSize: Design.Theme.captionSize
        wrapMode: Text.Wrap
    }
}
