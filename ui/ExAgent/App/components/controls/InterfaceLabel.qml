pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

// 03 · PiniAgent 的界面文字基线。代码、终端和富文本正文由各自的阅读器控制。
Label {
    font.family: Design.Theme.font
    font.pixelSize: Design.Theme.bodySize
    lineHeightMode: Text.FixedHeight
    // 大字号沿用用户设置，不能用正文的行高裁掉标题或多行提示。
    lineHeight: font.pixelSize <= 12 ? 18 : font.pixelSize <= 16 ? 22 : font.pixelSize + 8
    verticalAlignment: Text.AlignVCenter
}
