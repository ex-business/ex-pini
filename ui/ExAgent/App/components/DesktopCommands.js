// 桌面模块只声明固定动作。读操作不切换页面，配置写入带原值或版本，防止覆盖别的窗口。
function create(win, chat, settings, nav, terminal, dock, workbench, appearance, display, editor) {
    const commands = {}
    const add = (name, description, fields, call, read = false) => {
        commands[name] = { description, fields, call, read }
    }
    const fail = failure => ({failure})
    const done = () => ({ok:true})
    const context = () => ({
        project:chat.currentProjectId, workspace:chat.currentWorkspaceId, session:chat.currentSessionId,
        settings:settings.visible ? settings.category : -1, team:win.teamMode, flows:win.libraryMode,
        notifications:win.notificationMode, requirement:win.requirementMode, preview:chat.previewMode
    })
    add("desktop.context", "读取当前项目、工作区、会话与面板状态。", {}, context, true)
    const pages = {
        "teams.open": ["团队工作台", () => win.showTeams(false)],
        "flows.open": ["流程库", () => win.showWorkflowLibrary()],
        "notifications.open": ["通知中心", () => { if (!win.notificationMode) win.showNotifications() }],
        "browser.open": ["浏览器", () => dock.showPanel("browser")],
        "files.show": ["文件面板", () => win.revealFiles()],
        "terminal.open": ["终端工作台", () => terminal.showConsole()],
        "search.open": ["快速搜索", () => nav.begin(false)],
        "search.files": ["文件搜索", () => nav.begin(true)]
    }
    for (const [key, pair] of Object.entries(pages))
        add(key, "请求打开" + pair[0] + "，切换受原页面守卫限制。", {}, () => {
            if (settings.visible) return fail("请先关闭设置。")
            if (pair[1]() === false) return fail("当前会话不可打开此面板。")
            return {requested:true, context:context()}
        })
    for (const route of ["lan","ssh","bots","network","mobile","sharing","supervision","history","activity","mail","tasks"])
        add(route+".open-panel", "请求打开 " + route + " 模块原有面板。", {}, () => {
            if (settings.visible) return fail("请先关闭设置。")
            win.configureBuiltin(route)
            return {requested:true}
        })
    add("settings.open", "打开设置分类，0 外观、1 布局、2 聊天、3 编辑器、4 终端、5 Agent、6 插件。",
        {category:"integer"}, p => {
            if (p.category < 0 || p.category >= settings.categories.length) return fail("设置分类无效。")
            win.showSettings(p.category)
            return {requested:true, context:context()}
        })
    add("settings.close", "关闭设置页，不处理模态确认。", {}, () => { settings.finish(); return context() })
    const prefs = () => ({theme:appearance.theme, language:appearance.language, motion:appearance.motionEnabled,
        themes:appearance.themes.map(row=>row.id), languages:appearance.languages.map(row=>row.id)})
    add("settings.appearance", "读取主题、语言与动画设置。", {}, prefs, true)
    for (const field of ["theme","language"])
        add("settings."+field, "按当前值和目标标识切换 "+field+"。", {expected:"string",value:"string"}, p => {
            if (appearance[field] !== p.expected || !prefs()[field+"s"].includes(p.value)) return fail("选项已变化或不可用。")
            appearance[field] = p.value
            return appearance[field] === p.value ? prefs() : fail("未保存外观设置。")
        })
    add("settings.motion", "按原值切换动画。", {expected:"boolean",value:"boolean"}, p=>{
        if (appearance.motionEnabled !== p.expected) return fail("动画设置已变化。")
        appearance.motionEnabled = p.value
        return appearance.motionEnabled === p.value ? prefs() : fail("未保存动画设置。")
    })
    add("settings.editor", "读取编辑器字号、换行和版本。", {}, ()=>({values:editor.values}),true)
    add("settings.editor-save","按修订号保存字号与换行。",{fontSize:"integer",wrapMode:"integer",revision:"integer"},p=>{
        const error = editor.save(p.fontSize,p.wrapMode,p.revision)
        return error ? fail(error) : {values:editor.values}
    })
    add("settings.chat","读取当前项目和全局聊天配置。",{},()=>display.snapshot(chat.currentProjectId),true)
    add("settings.chat-save","保存当前项目聊天覆盖配置，传入完整 overrides。",
        {project:"string",revision:"integer",overrides:"object"},p=>{
            if (p.project !== chat.currentProjectId || chat.previewMode) return fail("项目已切换或处于预览。")
            return display.apply(2,p.project,p.overrides,p.revision) ? display.snapshot(p.project) : fail(display.error || "聊天配置未保存。")
        })
    add("notifications.list","读取可见员工通知，最多返回 100 项。",{},()=>{
        const rows=nav.visibleNotices()
        return {total:rows.length,items:rows.slice(0,100).map(r=>({id:r.id,session:r.session,title:r.title,
            employee:r.employeeId,read:r.read,pending:r.pending,category:r.category}))}
    },true)
    add("notifications.mark","标记当前可见通知的已读状态。",{id:"string",read:"boolean"},p=>{
        if(!nav.visibleNotices().some(row=>row.id===p.id)) return fail("通知已失效。")
        nav.notificationCenter.mark(p.id,p.read)
        return nav.visibleNotices().some(row=>row.id===p.id && row.read===p.read) ? done() : fail("通知状态未保存。")
    })
    add("agents.status","查询当前会话的模型、执行状态与待审批数量。",{},()=>({
        session:chat.currentSessionId,model:chat.agent.model,busy:chat.agent.busy,stopping:chat.agent.stopping,
        pending:chat.agent.pendingApprovalCount,profile:chat.agent.selectedProfile
    }),true)
    add("reviews.list","读取当前会话的审查批注。",{},()=>({session:chat.currentSessionId,items:chat.reviewNotes.slice(0,100)}),true)
    add("terminal.tabs","读取终端页签与选中标识。",{},()=>({items:terminal.historyBackend.tabHeaders,selected:terminal.selectedId}),true)
    add("terminal.select","按稳定标识选中终端，不输入命令。",{id:"string"},p=>{
        const idx=terminal.historyBackend.tabHeaders.findIndex(t=>t.id===p.id)
        if(idx<0)return fail("终端已关闭。")
        terminal.selectTab(idx)
        return terminal.selectedId===p.id ? done() : fail("终端切换失败。")
    })
    add("terminal.preferences","查询后台休眠设置。",{},()=>({enabled:terminal.historyBackend.hibernationEnabled,minutes:terminal.historyBackend.idleMinutes}),true)
    add("terminal.sleep-settings","配置后台空闲休眠，分钟范围 1 至 1440。",{enabled:"boolean",minutes:"integer"},p=>{
        const backend=terminal.historyBackend
        if(p.minutes<1 || p.minutes>1440)return fail("休眠时间超出范围。")
        backend.configureHibernation(p.enabled,p.minutes)
        return backend.hibernationEnabled===p.enabled && backend.idleMinutes===p.minutes ?
            done() : fail("休眠偏好未保存。")
    })
    add("terminal.activity","查询最近终端活动和休眠工作区。",{},()=>{
        const backend=terminal.historyBackend
        return {items:backend.terminalActivity.slice(0,100),sleeping:backend.sleepingWorkspaces.slice(0,100)}
    },true)
    // 只在当前工作区请求新 Shell，不接受外部可执行路径和命令文本。
    for (const action of ["new","split"])
        add("terminal."+action,"在当前工作区创建"+(action==="split"?"分屏":"终端")+"。",{project:"string",workspace:"string",confirm:"boolean"},p=>{
            const backend=terminal.historyBackend
            if(!p.confirm || chat.previewMode || !chat.workspacePath || chat.currentProjectId!==p.project ||
               chat.currentWorkspaceId!==p.workspace || !backend.ownsInput || settings.visible)
                return fail("请核对当前工作区及终端输入权限。")
            const previous=terminal.selectedId
            if(action==="split"){
                if(!previous || backend.current.cwd!==chat.workspacePath || terminal.pinnedId)
                    return fail("请选择当前工作区的单个终端。")
                terminal.splitTerminal()
            }else backend.shell(chat.workspacePath)
            return terminal.selectedId && terminal.selectedId!==previous ?
                {id:terminal.selectedId} : fail(backend.error || "终端尚未创建，请核对实际状态。")
        })
    return commands
}
