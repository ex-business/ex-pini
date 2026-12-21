pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ExAgent.App as Design

RowLayout {
    id: card
    required property QtObject controller
    required property string content
    required property string identity
    property string feedback: ""
    readonly property var window: card.Window.window
    // 只接受独立动作标识。模型无权指定任意方法、参数、路径、命令行或确认标志。
    readonly property string request: {
        if (content.length > 32768 || content.split("```pini-").length !== 2) return ""
        const m = content.match(/(?:^|\n)```pini-open[ \t]*\r?\n([a-zA-Z0-9.-]+(?: [^\r\n]{1,120})?)\r?\n```[ \t]*(?=\n|$)/)
        return m ? m[1] : ""
    }
    readonly property string action: request.split(" ")[0]
    readonly property string argument: request.slice(action.length).trim()
    // 参数只能是可见名称、普通相对路径或有边界的整数。工作区由当前桌面获取。
    readonly property bool safeText: !!argument && !/[\x00-\x1f\x7f\u200b-\u200f\u202a-\u202e\u2066-\u2069<>`]/.test(argument)
    readonly property bool project: action === "newProject" && safeText && !/[\\/:]/.test(argument)
    readonly property bool file: action === "previewFile" && safeText && !/[\\:]/.test(argument)
                                  && argument.split("/").every(part => !!part && !part.startsWith("."))
    readonly property bool sizeChange: ["editorSize","terminalSize"].includes(action) && /^(1[0-9]|2[0-4])$/.test(argument)
    readonly property bool wrap: ["wrapOn","wrapOff"].includes(action) && !argument
    readonly property string parameterLabel: project ? "新建项目" : file ? "预览文件" : action === "editorSize" ? "编辑器字号" : "终端字号"
    readonly property var pages: ({
        teams:"团队",flows:"流程库",notifications:"通知",browser:"浏览器",files:"文件",
        terminal:"终端",search:"搜索",fileSearch:"文件搜索",history:"历史记录",tasks:"任务",
        activity:"活动",supervision:"执行监督",mobile:"移动设备",sharing:"共享",
        lan:"局域网",ssh:"远程连接",bots:"机器人",network:"网络",mail:"邮件"
    })
    readonly property var categories: ["外观","布局","聊天","编辑器","终端设置","Agent","插件"]
    readonly property var choices: ({
        light:"Pini Blue",midnight:"午夜蓝",sakura:"樱花",forest:"森林",aurora:"极光",paper:"暖纸色",dark:"石墨深色",
        en:"English","zh-CN":"简体中文",motionOn:"开启动画",motionOff:"关闭动画"
    })
    readonly property bool setting: /^settings[0-6]$/.test(action)
    readonly property bool navigation: Object.prototype.hasOwnProperty.call(pages,action)
    readonly property bool supported: operation.supported || project || file || sizeChange || wrap ||
                                      (!argument && (navigation || setting || Object.prototype.hasOwnProperty.call(choices,action)))
    readonly property string label: project || file || sizeChange ? parameterLabel + " · " + argument :
                                    wrap ? (action === "wrapOn" ? "开启编辑器换行" : "关闭编辑器换行") : setting ? categories[Number(action.slice(-1))] : navigation ? pages[action] : choices[action] || ""
    visible: supported
    onIdentityChanged: feedback = ""
    onActionChanged: feedback = ""
    function invoke(name,args) {
        return JSON.parse(window.desktopCommand(name, JSON.stringify(args)))
    }
    function apply() {
        if (!supported || !window || typeof window.desktopCommand !== "function") {
            feedback = "请在主窗口操作"
            return
        }
        // 使用既有桌面控制器的页面守卫和原值校验；打开入口不等同于变更业务配置。
        const source = identity
        let response
        if (project) {
            if (typeof window.suggestProject !== "function" || !window.suggestProject(argument))
                feedback = "当前不可创建项目"
            else feedback = "请核对项目名称"
            return
        } else if (file) {
            const ctx = invoke("desktop.context", {})
            if (!ctx.workspace || !ctx.project || ctx.preview || !identity.startsWith(ctx.session + "/")) {
                feedback = "请先切换到对应的本机项目工作区。"
                return
            }
            response = invoke("files.preview", {project:ctx.project,workspace:ctx.workspace,path:argument})
            if (!response.failure) response = invoke("files.show", {})
        } else if (sizeChange || wrap) {
            if (action === "terminalSize") {
                const terminal = invoke("terminal.display", {})
                response = terminal.failure ? terminal : invoke("terminal.font",{expected:terminal.fontSize,value:Number(argument)})
            } else {
                const editor = invoke("settings.editor", {})
                response = editor.failure ? editor : invoke("settings.editor-save", {
                    fontSize:wrap ? editor.values.fontSize : Number(argument),
                    wrapMode:wrap ? Number(action === "wrapOn") : editor.values.wrapMode,revision:editor.values.revision})
            }
        } else if (setting) response = invoke("settings.open",{category:Number(action.slice(-1))})
        else if (navigation) {
            const methods = {teams:"teams.open",flows:"flows.open",notifications:"notifications.open",
                browser:"browser.open",files:"files.show",terminal:"terminal.open",search:"search.open",fileSearch:"search.files"}
            response = invoke(methods[action] || (action + ".open-panel"), {})
        } else {
            const current = invoke("settings.appearance",{})
            if (current.failure) { feedback = current.failure; return }
            const field = ["en","zh-CN"].includes(action) ? "language" : action.startsWith("motion") ? "motion" : "theme"
            const value = field === "motion" ? action === "motionOn" : action
            response = invoke("settings." + field, {expected:current[field],value:value})
        }
        if (source === identity)
            feedback = response.failure || (setting || navigation || file ? "已请求打开" : "已应用")
    }
    Design.OperationPreview {
        id: operation
        Layout.fillWidth: true
        controller: card.controller
        identity: card.identity
        action: card.action
        argument: card.argument
    }
    Design.DialogAction {
        visible: !operation.supported
        text: Design.UiText.get(card.setting || card.navigation || card.project || card.file ? "打开" : "应用") + " · " + Design.UiText.get(card.label)
        Layout.maximumWidth: card.width
        onClicked: card.apply()
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        visible: !operation.supported
        text: Design.UiText.get(card.feedback)
        wrapMode: Text.Wrap
        color: Design.Theme.secondary
    }
}
