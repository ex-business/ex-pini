pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id: root
    required property QtObject controller
    required property string identity
    required property string action
    required property string argument
    readonly property var labels: ({
        pluginInstall: "安装插件", pluginUpgrade: "升级插件", pluginApprove: "授权插件",
        pluginEnable: "启用插件", pluginDisable: "停用插件", sshAdd: "添加 SSH 主机",
        lanOn: "启用局域网节点", lanOff: "停用局域网节点",
        mobileStart: "启动本机移动接入", mobileStop: "停止移动接入"
    })
    readonly property bool supported: Object.prototype.hasOwnProperty.call(labels,action)
    readonly property string label: supported ? labels[action] : ""
    readonly property bool packageAction: action === "pluginInstall" || action === "pluginUpgrade"
    property string snapshot: ""
    property string detail: ""
    property string result: ""
    property bool busy: false
    spacing: 6
    visible: supported
    onIdentityChanged: reset()
    onArgumentChanged: reset()
    onActionChanged: reset()
    function reset() { snapshot = ""; detail = ""; result = "" }

    // 只允许固定业务动作；模型不能指定 QObject、调用方法、工作区或凭据。
    function invoke(service, operation, params) {
        if (!service) throw Error("当前实例未启用此服务。")
        const reply = service.operate(operation, params)
        if (!reply.ok) throw Error(reply.error || "操作未完成，请核对当前设置。")
        return reply.result
    }
    function prepare() {
        const c = controller
        const session = c.currentSessionId
        if (!session || c.previewMode || !identity.startsWith(session + "/")
                || !c.currentProposalTurn(session, identity.slice(session.length+1)))
            throw Error("该方案已过期，请在当前会话重新提出。")
        const arg = argument
        if (/[\x00-\x1f\x7f\u200b-\u200f\u202a-\u202e\u2066-\u2069]/.test(arg))
            throw Error("参数含不可见字符。")
        if (action.startsWith("plugin")) {
            if (packageAction ? !/^\/[^?#%\\]+$/.test(arg) || arg.split("/").includes("..")
                              : !/^local\.[a-z][a-z0-9-]{0,63}$/.test(arg))
                throw Error("请提供本机插件的完整目录或已安装的插件 ID。")
            const item = invoke(c.plugins, packageAction ? "preview-package" : "get",
                                packageAction ? {directory:arg} : {id:arg})
            const info = item.manifest
            const caps = (info.capabilities || []).join("、") || "无"
            const summary = info.id + "  ·  " + info.version + "\n" + arg + "\n声明能力  " + caps
            if (packageAction)
                return {service:c.plugins, op:action === "pluginInstall" ? "install" : "upgrade",
                        params:{directory:arg,expectedHash:item.hash}, data:item, text:summary+"\n仅安装，不自动授权或启用。"}
            const grant = action === "pluginApprove"
            // 重复授权会重置启用状态，不能用授权替代停用及在途任务检查。
            if (grant && (item.authorization !== 0 || item.state !== 0))
                throw Error("该版本已有授权或状态已变化，请核对插件。")
            if (action === "pluginEnable" && (item.authorization !== 1 || item.state !== 2))
                throw Error("请先授权未启用的插件版本。")
            if (action === "pluginDisable" && item.state !== 1)
                throw Error("只有已启用的插件可以停用。")
            return {service:c.plugins, op:grant ? "approve" : "enable", data:item,
                    params:grant ? {id:arg,hash:item.hash,grants:info.capabilities}
                                 : {id:arg,hash:item.hash,enabled:Number(action === "pluginEnable")},
                    text:summary + (grant ? "\n确认后授权以上全部能力，启用需另行确认。" : "")}
        }
        if (action === "sshAdd") {
            const m = arg.match(/^([a-zA-Z0-9][a-zA-Z0-9._-]{0,127})(?: (.{1,80}))?$/)
            if (!m) throw Error("请提供 SSH 配置中的别名和可选显示名称。")
            return {service:c.ssh,op:"add",params:{alias:m[1],name:m[2]||m[1]},
                    text:"主机别名  "+m[1]+"\n显示名称  "+(m[2]||m[1])+"\n仅保存本机配置，不连接或执行命令。"}
        }
        if (action === "mobileStart" || action === "mobileStop") {
            const start = action === "mobileStart"
            if (start ? !/^[1-9][0-9]{3,4}$/.test(arg) || Number(arg)<1024 || Number(arg)>65535 : !!arg)
                throw Error("请使用 1024 至 65535 的本机端口。")
            const status = invoke(c.mobile,"status",{})
            if (status.state !== (start ? 0 : 1)) throw Error("当前接入状态不支持该操作。")
            return {service:c.mobile,op:start?"start":"stop",data:status,
                    params:start?{address:"127.0.0.1",port:Number(arg)}:{},
                    text:start?"仅监听 127.0.0.1:"+arg:"停止 "+status.origin+"，现有接入将中断。"}
        }
        if (arg || !["lanOn","lanOff"].includes(action)) throw Error("请核对局域网操作。")
        const enabled = Number(action === "lanOn")
        const current = invoke(c.lanNodes,"status",{})
        return {service:c.lanNodes,op:"set-enabled",params:{enabled:enabled},data:[current.enabled,current.state],
                text:enabled?"允许局域网节点发现，不加入远端。":"停用本机局域网节点。"}
    }
    function handle() {
        if (busy || !supported) return
        busy = true
        const before = identity
        try {
            const plan = prepare()
            // 点击确认时重读清单与状态。目录内容或版本变化不能套用旧授权。
            const key = JSON.stringify([identity,action,argument,plan.params,plan.data])
            if (snapshot !== key) {
                result = snapshot ? "配置已变化，请重新核对。" : ""
                snapshot = key
                detail = plan.text
                return
            }
            reset()
            const reply = invoke(plan.service,plan.op,plan.params)
            if (identity !== before) return
            result = packageAction && !reply.manifest && !reply.version
                    ? "安装请求已受理，请在插件管理中核对进度。"
                    : label+"已完成  "+(reply.id || reply.origin || argument)
        } catch (e) {
            reset()
            result = e.message || "未取得执行结果，请先核对状态。"
        } finally { busy = false }
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        text: root.detail
        visible: !!text
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
    }
    RowLayout {
        Layout.fillWidth: true
        Design.DialogAction {
            text: root.snapshot ? "确认" + root.label : root.packageAction ? "检查插件" : "预览 · " + root.label
            enabled: !root.busy
            onClicked: root.handle()
        }
        Design.DialogAction {
            text: "取消"
            visible: !!root.snapshot
            onClicked: root.reset()
        }
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        text: root.result
        textFormat: Text.PlainText
        visible: !!text
        wrapMode: Text.Wrap
        color: Design.Theme.secondary
    }
}
