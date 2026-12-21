// 桌面模块只声明固定动作。读操作不切换页面，配置写入带原值或版本，防止覆盖别的窗口。
function create(win, chat, settings, nav, terminal, dock, workbench, appearance, display, editor, preferences, browser) {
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
    // 员工执行由流程引擎管理；打开需求不会派发模型或改变审批结果。
    add("requirements.open","在当前桌面打开项目的需求主会话，不启动执行。",
        {project:"string",requirement:"string"}, p => {
            if (settings.visible || chat.previewMode) return fail("当前会话不可打开此面板。")
            const record = (chat.teamRuntime.data.requirements || []).find(r => r.project === p.project && r.id === p.requirement)
            if (!record?.versions?.length) return fail("需求不存在或项目不匹配。")
            win.showRequirementConversation(p.project,p.requirement,true)
            return {requested:true,context:context()}
        })
    add("requirements.delivery","按项目、需求和修订读取团队执行摘要，不返回消息正文或文件。",
        {project:"string",requirement:"string",revision:"integer"}, p => {
            const delivery = chat.teamRuntime.conversationDelivery(p.project,p.requirement,p.revision)
            return delivery.id ? delivery : fail("未找到对应的执行批次。")
        },true)
    add("search.query","按快速跳转规则查找正式项目、团队、成员和会话。",{query:"string"},p=>({items:nav.queryTargets(p.query)}),true)
    add("search.scan","请求扫描当前工作区文件。",{project:"string",workspace:"string"},p=>nav.queryFiles(p,true))
    add("search.matches","查询本次文件索引，loading 结束后读取最终结果。",
        {project:"string",workspace:"string",id:"string",query:"string"},p=>nav.queryFiles(p,false),true)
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
            employee:r.employeeId,request:r.requestId,handled:r.handled,read:r.read,pending:r.pending,category:r.category}))}
    },true)
    add("notifications.mark","标记当前可见通知的已读状态。",{id:"string",read:"boolean"},p=>{
        const current=nav.visibleNotices().find(row=>row.id===p.id || row.previousIds?.includes(p.id))
        if(!current) return fail("通知已失效。")
        nav.notificationCenter.mark(current.id,p.read)
        return nav.visibleNotices().some(row=>row.id===current.id && row.read===p.read) ? done() : fail("通知状态未保存。")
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
    browserActions(add,fail,chat,browser)
    preferenceActions(add,fail,chat,preferences,appearance,display)
    return commands
}

// 只交出当前浏览器分区的操作能力，不返回 Cookie、地址历史或网页正文。
function browserActions(add,fail,chat,browser) {
    function command(action,title,fields,run,read=false) {
        add("browser."+action,title,Object.assign({project:"string",workspace:"string"},fields),p=>{
            if(chat.previewMode || !browser.available || p.project!==chat.currentProjectId ||
               p.workspace!==chat.currentWorkspaceId || p.workspace!==browser.workspaceId)
                return fail("浏览器工作区已改变。")
            return run(p,browser.profileCatalog)
        },read)
    }
    command("profiles","查询工作区浏览器配置。",{},(p,c)=>({
        items:c.profiles(p.workspace), selected:c.selected(p.workspace)
    }),true)
    command("create","新增浏览器配置。",{name:"string"},(p,c)=>{
        const id=c.create(p.workspace,p.name)
        if(!id)return fail("浏览器配置名称重复或不可用。")
        if(browser.visible)browser.activate()
        return {id}
    })
    command("select","切换浏览器配置。",{profile:"string",expected:"string"},(p,c)=>{
        if(c.selected(p.workspace)!==p.expected || !c.profiles(p.workspace).some(x=>x.id===p.profile))
            return fail("目标配置不可用或当前选择已变化。")
        browser.choose(p.profile)
        return c.selected(p.workspace)===p.profile ? {selected:p.profile} : fail("配置切换失败。")
    })
    function pages(action,title,fields,run,read=false) {
        command(action,title,Object.assign({profile:"string"},fields),(p,c)=>{
            const view=browser.currentPages
            if(!browser.visible || !view?.ready || browser.selectedProfile!==p.profile ||
               c.selected(p.workspace)!==p.profile || view.partition!==c.partition(p.workspace,p.profile))
                return fail("请先打开对应配置的浏览器。")
            return run(p,view,c)
        },read)
    }
    const status=v=>({count:v.tabCount,index:v.current,loading:!!v.web?.loading})
    pages("tabs","读取当前页签序号和数量。",{},(p,v)=>status(v),true)
    pages("activate","按序号选中页签。",{index:"integer"},(p,v)=>{
        if(p.index<0 || p.index>=v.tabCount)return fail("页签不存在。")
        v.activateTab(p.index)
        return status(v)
    })
    pages("navigate","确认后在新页签打开 HTTP 或 HTTPS 地址。",{url:"string",confirm:"boolean"},(p,v,c)=>{
        const url=c.address(p.url)
        if(!p.confirm || !url.toString() || !c.allowed(url))return fail("请确认目标地址。")
        v.addTab(url.toString())
        return {requested:true,index:v.current}
    })
}

// 设置值只通过现有单例保存，确保桌面预览和持久化共享版本检查。
function preferenceActions(add,fail,chat,terminal,appearance,display) {
    add("settings.metrics","读取主题设计参数。",{},()=>({values:appearance.metrics}),true)
    add("settings.metric","按原值调整单个主题参数。",{key:"string",expected:"integer",value:"integer"},p=>{
        if(appearance.metrics[p.key]!==p.expected || !appearance.setMetric(p.key,p.value))
            return fail(appearance.configurationError || "参数已变化或超出范围。")
        return {values:appearance.metrics}
    })
    add("settings.themes-reload","重读主题包。",{},()=>{
        appearance.reloadThemes()
        return appearance.configurationError ? fail(appearance.configurationError) : {items:appearance.themes.map(row=>row.id)}
    })
    add("settings.chat-global","按版本保存全局聊天显示设置。",{values:"object",revision:"integer"},p=>{
        return display.apply(1,"",p.values,p.revision) ? display.snapshot(chat.currentProjectId) :
            fail(display.error || "保存失败。")
    })
    add("settings.chat-reset","确认恢复项目的全局聊天设置。",{project:"string",revision:"integer",confirm:"boolean"},p=>{
        if(!p.confirm || chat.previewMode || p.project!==chat.currentProjectId)return fail("请确认当前项目。")
        return display.removeProject(p.project,p.revision) ? display.snapshot(p.project) : fail(display.error || "恢复失败。")
    })
    add("terminal.display","读取终端字号和主题，不输出启动参数和快速命令内容。",{},()=>({
        fontSize:terminal.values.fontSize,theme:terminal.values.theme
    }),true)
    add("terminal.font","按当前字号更新终端字号。",{expected:"integer",value:"integer"},p=>{
        if(terminal.values.fontSize!==p.expected)return fail("终端字号已变化。")
        const error=terminal.saveFontSize(p.value)
        return error ? fail(error) : {fontSize:terminal.values.fontSize}
    })
    add("terminal.configure","确认保存后续 Shell 参数与快速命令。config 含 shell、arguments、commands。",
        {confirm:"boolean",config:"object"},p=>{
            const c=p.config
            if(!p.confirm || Object.keys(c).length!==3 ||
               !["shell","arguments","commands"].every(k=>typeof c[k]==="string"))
                return fail("请确认终端配置及字段类型。")
            const error=terminal.save(c.shell,c.arguments,c.commands)
            return error ? fail(error) : {ok:true}
        })
    for(const action of ["enable","reset-availability"])
        add("accounts."+action,action==="enable"?"确认切换账号状态，0 停用、1 启用。":"确认重新检查账号可用性。",
            Object.assign({id:"string",confirm:"boolean"},action==="enable"?{state:"integer"}:{}),p=>{
                const accounts=chat.agent.accounts
                if(!p.confirm || !accounts?.writable || chat.previewMode)return fail("请核对授权和账号配置。")
                if(action==="enable" && ![0,1].includes(p.state))return fail("账号状态无效。")
                const ok=action==="enable"?accounts.setEnabled(p.id,p.state===1):accounts.resetAvailability(p.id)
                return ok ? {ok:true} : fail(accounts.error || "账号状态未更新。")
            })
}
