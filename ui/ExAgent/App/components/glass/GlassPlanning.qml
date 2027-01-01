pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 项目会话被切到工作台时仍保留最近回合。只展示已核对的会话状态，
// 具体方案、授权和是否可重试由原会话判断，工作台不预览令牌、不发请求给模型。
QtObject {
    id: plan
    required property var agent
    required property string session
    // 0–5 对应 content::TaskState。6 为初始或无记录，7 为连接不可用，均只供界面展示。
    enum Phase { Created = 0, Running = 1, Complete = 2, Failed = 3, Cancelled = 4, Interrupted = 5, Unknown = 6, Unavailable = 7 }
    property int last: GlassPlanning.Unknown
    readonly property bool busy: !!session && !!agent.busy
    readonly property bool approval: busy && !!agent.approval?.token
    readonly property int phase: !session ? GlassPlanning.Unknown : busy ? GlassPlanning.Running : last
    readonly property bool attention: approval || phase === GlassPlanning.Unavailable || phase === GlassPlanning.Failed || phase === GlassPlanning.Interrupted
    readonly property bool known: phase !== GlassPlanning.Unknown
    readonly property string badge: Design.UiText.get(approval ? "待审批"
        : busy ? "处理中"
        : phase === GlassPlanning.Unavailable ? "待核对"
        : phase === GlassPlanning.Failed ? "未完成"
        : phase === GlassPlanning.Interrupted ? "待核对"
        : phase === GlassPlanning.Cancelled ? "已取消"
        : phase === GlassPlanning.Complete ? "已更新" : "")
    readonly property string title: Design.UiText.get(approval ? "需要你确认操作"
        : busy ? "正在处理需求"
        : phase === GlassPlanning.Unavailable ? "暂时无法获取进度"
        : phase === GlassPlanning.Failed ? "会话执行失败"
        : phase === GlassPlanning.Interrupted ? "会话已中断"
        : phase === GlassPlanning.Cancelled ? "会话已取消"
        : phase === GlassPlanning.Complete ? "会话已更新" : "")
    readonly property string detail: Design.UiText.get(approval ? "请到原会话核对操作和权限。"
        : busy ? "正在等待本轮结果，无需重复发送。"
        : phase === GlassPlanning.Unavailable ? "请检查桌面连接，核对原会话后再操作。"
        : phase === GlassPlanning.Failed ? "请先查看原会话中的失败原因。"
        : phase === GlassPlanning.Interrupted ? "请先核对原回合结果，避免重复发送。"
        : phase === GlassPlanning.Cancelled ? "本轮已停止，原对话仍可查看。"
        : phase === GlassPlanning.Complete ? "请查看最新回复，核对下一步安排。" : "")
    readonly property string link: Design.UiText.get(approval ? "查看审批" :
        phase === GlassPlanning.Failed ? "查看原因" :
        phase === GlassPlanning.Interrupted ? "查看原会话" : "查看会话")

    function invalidate() {
        last = GlassPlanning.Unknown
        if (session && !busy) Qt.callLater(refresh)
    }
    function refresh() {
        const key = session
        if (!key || busy) return
        // 沿用执行记录的最近回合索引，避免按消息末行猜测结果。只保留本会话的数值，
        // 其他会话以及审批凭据均不放入工作台。流式输出和布局切换不重复查询。
        const rows = agent.workspaceActivity(false)
        const row = typeof rows?.find === "function" ? rows.find(r => r?.session === key) : null
        if (key !== session || busy) return
        last = typeof rows?.find !== "function" ? GlassPlanning.Unavailable :
               row && Number.isInteger(row.state) &&
               row.state >= GlassPlanning.Complete && row.state <= GlassPlanning.Interrupted ?
               row.state : GlassPlanning.Unknown
    }
    onSessionChanged: invalidate()
    onBusyChanged: invalidate()
    Component.onCompleted: invalidate()
    property Connections updates: Connections {
        target: plan.session ? plan.agent : null
        function onRunEnded(session, run, state, title) {
            if (plan.session === session) plan.invalidate()
        }
    }
}
