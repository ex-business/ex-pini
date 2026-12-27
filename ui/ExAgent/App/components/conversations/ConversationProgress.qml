pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 只展示本轮摘要。展开复用会话侧栏，不重建输入框或代替用户批准。
RowLayout {
    id: bar
    required property string summary
    required property string count
    required property bool expanded
    property bool attention: false
    property string action: ""
    signal toggleRequested()
    signal actionRequested()
    spacing: width < 560 ? 4 : 12
    Design.InterfaceLabel {
        visible: bar.width >= 500
        text: Design.UiText.get("团队进度")
        font.pixelSize: Design.Theme.bodySize
        font.weight: Font.Medium
        color: Design.Theme.accent
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        text: bar.summary
        textFormat: Text.PlainText
        font.pixelSize: Design.Theme.bodySize
        color: bar.attention ? Design.Theme.warning : Design.Theme.text
        wrapMode: Text.Wrap
        maximumLineCount: bar.width < 560 || bar.attention ? 3 : 2
        elide: Text.ElideRight
        ToolTip.visible: hover.hovered && truncated
        ToolTip.text: text.replace(/&/g,"&amp;").replace(/</g,"&lt;")
        HoverHandler { id: hover }
    }
    Design.InterfaceLabel {
        visible: !!text
        text: bar.count
        font.pixelSize: Design.Theme.captionSize
        color: Design.Theme.secondary
    }
    Design.DialogAction {
        visible: !!bar.action
        text: bar.action
        primary: true
        onClicked: bar.actionRequested()
    }
    Design.DialogAction {
        quiet: true
        text: Design.UiText.get(bar.expanded ? "收起分工" : "查看分工")
        onClicked: bar.toggleRequested()
    }
}
