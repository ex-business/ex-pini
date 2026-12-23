pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 卡片只显示本轮的来源与摘要。正文和文件清单留到打开时读取。
Design.ConversationDocumentCard {
    required property var entry
    // 仅需求、分析和评审类文档使用封面，频繁出现的开发记录保持紧凑。
    featured: ["analysis", "review", "acceptance"].includes(entry.stage)
    readonly property string kind: Design.UiText.get(({
        development: "实现说明", validation: "验证报告", analysis: "需求文档",
        decomposition: "任务分解", review: "评审报告", acceptance: "验收报告"
    })[entry.stage] || entry.label || "节点成果")
    text: [entry.title, kind].filter(Boolean).join(" · ")
    subtitle: [
        entry.revision ? Design.UiText.format("需求 v%1", [entry.revision]) : "",
        entry.round ? Design.UiText.format("第 %1 轮", [entry.round]) : entry.employee || "",
        Design.UiText.get("文件与验证入口")
    ].filter(Boolean).join(" · ")
}
