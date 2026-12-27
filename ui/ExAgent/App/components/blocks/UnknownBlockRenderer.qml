pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 未注册内容不解释、不运行，也不把底层载荷回退为可见正文。
Design.BlockRendererContent {
    implicitHeight: warning.implicitHeight + 18
    Rectangle { anchors.fill: parent; color: Design.Theme.surface; radius: Design.Theme.controlRadius }
    Text {
        id: warning
        x: 12; y: 9; width: Math.max(0, parent.width - 24)
        text: Design.UiText.get("暂不支持此内容 · 未找到可用的渲染插件")
        font.family: Design.Theme.font
        font.pixelSize: Design.Theme.captionSize; wrapMode: Text.Wrap; textFormat: Text.PlainText
        color: Design.Theme.secondary
    }
}
