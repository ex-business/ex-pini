pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 卡片只显示本轮的来源与摘要。正文和文件清单留到打开时读取。
AbstractButton {
    id: card
    required property var entry
    readonly property string kind: Design.UiText.get(({
        development: "实现说明", validation: "验证报告", analysis: "需求文档",
        decomposition: "任务分解", review: "评审报告", acceptance: "验收报告"
    })[entry.stage] || entry.label || "节点成果")
    text: [entry.title, kind].filter(Boolean).join(" · ")
    readonly property string subtitle: [
        entry.revision ? Design.UiText.format("需求 v%1", [entry.revision]) : "",
        entry.round ? Design.UiText.format("第 %1 轮", [entry.round]) : String(entry.run || "").slice(0, 8),
        Design.UiText.get("文件与验证入口")
    ].filter(Boolean).join(" · ")
    implicitHeight: 64
    implicitWidth: 160
    horizontalPadding: 16
    hoverEnabled: true
    activeFocusOnTab: true
    Accessible.name: text + " · " + subtitle
    background: Rectangle {
        radius: 6
        color: card.hovered || card.down ? Design.Theme.hover : Design.Theme.sidebar
        border.color: card.visualFocus ? Design.Theme.accent : Design.Theme.border
    }
    contentItem: RowLayout {
        spacing: 12
        Design.Icon { name: "file" }
        ColumnLayout {
            spacing: 4
            Layout.fillWidth: true
            Label {
                Layout.fillWidth: true
                text: card.text
                textFormat: Text.PlainText
                color: Design.Theme.text
                font.pixelSize: 13
                font.weight: Font.Medium
                elide: Text.ElideRight
            }
            Label {
                Layout.fillWidth: true
                text: card.subtitle
                textFormat: Text.PlainText
                color: Design.Theme.secondary
                font.pixelSize: 12
                elide: Text.ElideRight
            }
        }
        Design.Icon { name: "right"; implicitWidth: 14; implicitHeight: 14 }
    }
    ToolTip.visible: hovered && (contentItem.width < 300 || text.length > 28)
    ToolTip.text: Accessible.name
    ToolTip.delay: 500
}
