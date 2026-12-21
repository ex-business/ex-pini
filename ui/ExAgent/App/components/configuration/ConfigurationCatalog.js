.pragma library

// 设置描述只负责导航和作用范围；专业模块继续拥有校验、保存和执行协议。
var editorTerminal = [
    {id: 3, title: "编辑器显示", scope: "全局编辑器显示", effect: "字号与换行仅影响显示，普通及大文件编辑器共用。"},
    {id: 0, title: "语言服务", scope: "按语言复用", effect: "点击连接后启动本机 stdio LSP；大文件模式不可用。"},
    {id: 4, title: "终端显示", scope: "全局终端显示", effect: "字号保存后即时应用，运行中的终端继续执行。"},
    {id: 1, title: "终端偏好", scope: "全局终端设置", effect: "Shell 和启动参数用于新终端；快速命令保存后可用，选择时只填入输入区。"},
    {id: 2, title: "终端主题", scope: "终端配色", effect: "Ghostty / Warp 主题由终端模块导入，配色即时应用；不替换工作台主题。"}
]
