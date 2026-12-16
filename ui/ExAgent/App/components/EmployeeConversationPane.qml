pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 员工会话只贡献归属与授权入口，共享原聊天列表、草稿、选区和输入法实现。
Design.ScopedConversationPane {
    id: root
    required property string memberId
    property string projectId: ""
    // 快捷引导沿用会话的追加草稿逻辑，不直接发送或改动员工配置。
    emptyConversationTitle: speakerName ? Design.UiText.format("和%1聊聊工作", [speakerName]) : heading
    conversationStarters: [
        {label: Design.UiText.get("了解分工"), prompt: Design.UiText.get("请介绍你在当前项目中的职责和可以协助的工作。")},
        {label: Design.UiText.get("调整偏好"), prompt: Design.UiText.get("我想调整你的工作偏好，请先说明当前设置，再和我确认修改方案。")},
        {label: Design.UiText.get("查看记忆"), prompt: Design.UiText.get("请列出当前会话可见的记忆和适用范围。")}
    ]
    inlinePeople: true
    rememberContextSelection: true
    compactContextSelection: true
    identityKey: memberId ? memberId + ":" + projectId : ""
    loadContexts: () => memberId ? runtime.employeeConversationContexts(memberId, projectId) : []
    openContext: binding => runtime.openEmployeeConversation(memberId, binding)
}
