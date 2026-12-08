pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

Design.ScopedConversationPane {
    id: root
    // 1 团队、2 流程、3 需求；与插件的归属数字契约一致。
    required property int kind
    required property string ownerId
    property string projectId: ""
    identityKey: ownerId ? kind + ":" + ownerId + ":" + projectId : ""
    loadContexts: () => runtime.configurationConversationContexts(kind, ownerId, projectId)
    openContext: binding => runtime.openConfigurationConversation(kind, ownerId, binding)
    contextLabel: Design.UiText.get("主会话执行上下文")
    openLabel: Design.UiText.get("打开主会话")
    restoreLabel: Design.UiText.get("恢复主会话")
    heading: Design.UiText.get(kind === 1 ? "团队主会话" : kind === 2 ? "流程主会话" : "需求与计划")
    emptyDescription: Design.UiText.get("选择已授权的员工与项目上下文，通过会话讨论方案。消息和草稿独立保留。")
    unavailableDescription: Design.UiText.get("当前归属下没有可读取的执行上下文，请先配置团队任职与项目授权。")
    readonlyDescription: Design.UiText.get("会话先形成方案；实际配置变更仍需在配置界面预览并确认，不会自动执行。")
}
