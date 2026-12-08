pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design
import QtQuick.Controls

Button {
    id: action
    property bool primary: false
    property bool quiet: false
    property bool destructive: false
    transform: Design.PressFeedback { button: action }
    leftPadding: 12; rightPadding: 12; topPadding: 7; bottomPadding: 7
    implicitWidth: Math.max(52, contentItem.implicitWidth + leftPadding + rightPadding)
    implicitHeight: Design.Theme.dialogButtonHeight
    hoverEnabled: true
    readonly property string caption: {
        const plain = text.replace(/&/g,"")
        return ({Close:Design.UiText.get("关闭"), Cancel:Design.UiText.get("取消"), OK:Design.UiText.get("确定")})[plain] || plain
    }
    // 自绘控件使用同一活动配色组，避免后台窗口切换调色板后出现黑底黑字。
    // 禁用仍由 enabled 显式控制，不改变业务可操作性或宿主的深浅色覆盖。
    readonly property color emphasisText: Design.Theme.readableForeground(emphasisSurface, palette.active.brightText, palette.active.window)
    readonly property color emphasisSurface: palette.active.accent
    Accessible.name: caption
    ToolTip.visible: hovered && captionLabel.truncated
    ToolTip.text: caption
    ToolTip.delay: 500
    contentItem: Text {
        id: captionLabel
        text: action.caption; textFormat: Text.PlainText; font: action.font
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
        color: !action.enabled ? action.palette.placeholderText : action.primary ? (action.destructive ? Design.Theme.tokens.onDanger : action.emphasisText) : action.destructive ? Design.Theme.danger : action.palette.windowText
    }
    background: Rectangle {
        radius: Design.Theme.controlRadius
        // 次要动作沿用 Figma 的细边框；安静动作只在悬停时提供表面反馈。
        color: action.primary && action.enabled ? (action.destructive ? Design.Theme.danger : action.emphasisSurface) : action.quiet && !action.hovered && !action.down ? "transparent" : action.hovered && action.enabled ? action.palette.active.button : action.quiet ? action.palette.active.button : action.palette.active.window
        border.color: action.visualFocus ? action.palette.active.highlight : !action.primary && !action.quiet ? action.palette.active.mid : "transparent"
    }
}
