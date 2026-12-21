pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

Design.ScopedConversationPane {
    id: root
    // 1 团队、2 流程、3 需求；与插件的归属数字契约一致。
    required property int kind
    required property string ownerId
    planningModes: kind === 2 || kind === 3 || kind === 4
    conversationStarters: kind === 1 && guidePrompt ? [
        { label: Design.UiText.get("引导我配置"), prompt: guidePrompt },
        { label: Design.UiText.get("调整分工"), prompt: Design.UiText.get("请根据现有成员和职责，先问我想调整什么，再给出分工变更方案，等我确认后再应用。") },
        { label: Design.UiText.get("模型与技能"), prompt: Design.UiText.get("请先列出团队可用的模型和技能，再逐步引导我为员工配置，等我确认后再应用。") }
    ] : []
    property string projectId: ""
    identityKey: ownerId ? kind + ":" + ownerId + ":" + projectId : ""
    loadContexts: () => runtime.configurationConversationContexts(kind, ownerId, projectId)
    openContext: binding => runtime.openConfigurationConversation(kind, ownerId, binding)
    emptyConversationTitle: kind===4?Design.UiText.get("和 AI 团队一起，把目标变成成果"):kind===2?Design.UiText.get("希望 AI 怎样协作？"):kind===1?Design.UiText.get("和团队聊聊分工"):""
    emptyConversationDescription: kind===4?Design.UiText.get("描述你的目标。团队会通过交流整理需求、形成文档，并提出可审核的实施计划。") : ""
    openOnContextSelection: kind === 2 || kind === 1 || kind === 3 || kind === 4
    showPeople: true
    inlinePeople: true
    rememberContextSelection: true
    compactContextSelection: true
    speakerName: selectedContext?.employeeName || ""
    composerHint: kind === 4 ? Design.UiText.get("描述你想完成的目标，或让我帮你组建团队、配置员工…")
                : kind === 2 ? Design.UiText.get(setup ? "描述流程步骤，按 Enter 发送，确认后保存草稿…" : "描述你希望怎样协作…")
                : kind === 3 ? Design.UiText.get("继续讨论需求和计划…") : ""
    contextLabel: Design.UiText.get("主会话执行上下文")
    openLabel: Design.UiText.get("打开主会话")
    restoreLabel: Design.UiText.get("恢复主会话")
    heading: Design.UiText.get(kind === 1 ? "团队主会话" : kind === 2 ? "流程设计会话" : "需求与计划")
    emptyDescription: Design.UiText.get("选择已授权的员工与项目上下文，通过会话讨论方案。消息和草稿独立保留。")
    unavailableDescription: Design.UiText.get("当前归属下没有可读取的执行上下文，请先配置团队任职与项目授权。")
    readonlyDescription: ""
    introduction:kind===2 && !setup?triggerIntroduction:null
    Component {
        id:triggerIntroduction
        Design.WorkflowTriggerIntroduction {
            onConfigureRequested:text=>root.appendDraftReference(text)
        }
    }
}
