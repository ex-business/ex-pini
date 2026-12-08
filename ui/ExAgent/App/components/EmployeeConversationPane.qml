pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

ColumnLayout {
    id: root
    required property ChatController controller
    // 插件通过 QObject 接口注入，运行时实例提供会话方法。
    readonly property var runtime:controller.teamRuntime
    required property string memberId
    property string projectId: ""
    property var contexts: []
    property string bindingId: ""
    property string sessionId: ""
    property string failure: ""
    property bool selecting: false
    signal fileRequested(string path)
    signal imageRequested(var image)
    signal approvalRequested()
    spacing: 12

    function refresh() {
        const next=runtime.employeeConversationContexts(memberId, projectId)
        // 无授权变化时保留选择器模型，周期复核不能打断正在打开的下拉列表。
        if(JSON.stringify(contexts)!==JSON.stringify(next))contexts=next
        // 多项目任职不擅自选择上下文；仅有一个时可直接恢复长期会话。
        if (!contexts.some(c => c.binding === bindingId)) {
            if(sessionId)failure=Design.UiText.get("员工会话授权已失效，请重新选择有效任职。")
            bindingId = contexts.length === 1 ? contexts[0].binding : ""
            sessionId = ""
        }
        const existing = contexts.find(c => c.binding === bindingId)?.session || ""
        if (!existing) sessionId=""
        if (existing) {
            // 自动恢复也经过宿主授权入口，不以本地历史标识绕过当前读取权限。
            if (visible && (sessionId!==existing || controller.currentSessionId!==existing)) openConversation()
        }
    }
    function openConversation() {
        if (!bindingId) return
        selecting=true
        try {
            const result = runtime.openEmployeeConversation(memberId, bindingId)
            failure = result.error || ""
            sessionId = result.session || ""
            // 重新授权并成功恢复后，先前的拒绝提示已失效；失败历史仍保留在原记录中。
            if(sessionId)controller.clearError()
        } finally { selecting=false }
    }
    onMemberIdChanged: { bindingId=""; sessionId=""; failure=""; refresh() }
    onProjectIdChanged: { bindingId=""; sessionId=""; failure=""; refresh() }
    onVisibleChanged: if (visible) refresh()
    // 每个渲染实例独立清理旧选区、锚点与惯性，切换员工不能沿用上一会话的滚动状态。
    onSessionIdChanged:Qt.callLater(()=>transcript.resetForSession())
    Connections {
        target:root.runtime
        function onChanged() {if(root.visible)authorizationRefresh.restart()}
    }
    Timer {id:authorizationRefresh;interval:160;onTriggered:root.refresh()}
    // 授权目录可由其他窗口修改；可见时定期复核，不能只等运行任务事件。
    Timer {interval:2000;repeat:true;running:root.visible&&!!root.memberId;onTriggered:root.refresh()}
    Connections {
        target:root.controller
        function onSessionChanged() {
            if(root.visible && root.controller.currentSessionId===root.sessionId) transcript.resetForSession()
        }
    }
    Component.onCompleted: refresh()
    RowLayout {
        visible:root.contexts.length>1 || !root.sessionId
        Layout.fillWidth: true
        Design.DialogSelect {
            Layout.fillWidth: true
            model: [{binding:"",label:Design.UiText.get("选择项目与任职上下文")}].concat(root.contexts)
            textRole: "label"
            currentIndex: Math.max(0, root.contexts.findIndex(c => c.binding === root.bindingId) + 1)
            Accessible.name: Design.UiText.get("员工会话上下文")
            onActivated: index => { root.bindingId=index>0?root.contexts[index-1].binding:""; root.sessionId=""; root.failure="" }
        }
        Design.DialogAction {
            text: Design.UiText.get(root.sessionId ? "恢复员工会话" : "打开员工会话")
            enabled: !!root.bindingId && root.controller.projects.writable
            onClicked: root.openConversation()
        }
    }
    Label {
        visible: !!root.failure || !!root.controller.errorMessage
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        text: Design.UiText.error(root.failure || root.controller.errorMessage)
        color: Design.Theme.warning
    }
    Design.WorkbenchEmptyState {
        visible: !root.sessionId
        Layout.fillWidth: true
        heading: Design.UiText.get(root.contexts.length ? "员工主会话" : "尚未绑定执行上下文")
        description: Design.UiText.get(root.contexts.length ? "选择任职上下文后打开会话。消息与草稿独立保存，任务执行记录在参与会话中查看。" : "请先在团队配置中绑定项目、工作区和账号。已有任务记录仍可在参与会话中查看。")
    }
    Design.ChatScrollView {
        id: transcript
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: !!root.sessionId && root.controller.currentSessionId === root.sessionId
        controller: root.controller
        onFileRequested: path => root.fileRequested(path)
        onImageRequested: image => root.imageRequested(image)
    }
    Item { visible: !transcript.visible; Layout.fillHeight: true }
    Label {
        visible: transcript.visible
        Layout.fillWidth: true
        text: Design.UiText.get("员工沟通使用只读权限；配置意见为提案，任务执行与配置变更需另行确认。")
        color: Design.Theme.secondary
        font.pixelSize: 12
        wrapMode: Text.Wrap
    }
    Design.Composer {
        textSendButton:true
        Layout.fillWidth: true
        visible: transcript.visible
        controller: root.controller
        // 本地回显不经过 Agent 输入策略，员工会话不能降级为本地模拟回复。
        enabled:root.controller.agent.account!==0 || root.controller.agent.nativeAvailable
        onSubmitted: transcript.revealLatest()
        onApprovalRequested:root.approvalRequested()
    }
}
