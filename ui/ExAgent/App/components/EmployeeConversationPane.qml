pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 员工会话只贡献归属与授权入口，共享原聊天列表、草稿、选区和输入法实现。
Design.ScopedConversationPane {
    id: root
    required property string memberId
    property string projectId: ""
    inlinePeople: true
    rememberContextSelection: true
    compactContextSelection: true
    identityKey: memberId ? memberId + ":" + projectId : ""
    loadContexts: () => memberId ? runtime.employeeConversationContexts(memberId, projectId) : []
    openContext: binding => runtime.openEmployeeConversation(memberId, binding)
}
