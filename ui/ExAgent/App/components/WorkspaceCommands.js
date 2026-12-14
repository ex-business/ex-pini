// 所有命令使用桌面当前工作区。拒绝相对路径穿越及从其他页签沿用的操作。
function create(chat, workspace, panel) {
    const commands = {}
    // 重开同一路径后版本号可能归零，写入还需匹配最近读取的文档实例。
    let previousDocument=null
    let instance=""
    function identify(d) {
        if(previousDocument!==d) {
            previousDocument=d
            instance=Date.now().toString(36)+"-"+Math.random().toString(36).slice(2)
        }
        return instance
    }
    const fail = failure => ({failure})
    function add(name,description,fields,call,read=false) {
        commands[name] = {description,fields:Object.assign({project:"string",workspace:"string"},fields),read,
            call:p=>{
                if(chat.previewMode || !workspace.writableWorkspace || p.project!==chat.currentProjectId ||
                   p.workspace!==chat.currentWorkspaceId || workspace.rootPath!==chat.workspacePath)
                    return fail("请先切换到对应的本机项目工作区。")
                return call(p)
            }}
    }
    const status=()=>({path:workspace.activePath,tabs:workspace.tabs,unsaved:workspace.hasUnsaved,language:workspace.language})
    add("files.tabs","读取工作区页签及未保存状态。",{},status,true)
    add("files.list","读取目录直接子项，根目录使用 . ，offset 从 0 开始。",{directory:"string",offset:"integer"},p=>{
        const dir=p.directory==="." ? "" : p.directory
        if(dir.startsWith("/") || dir.includes("\\") || dir.split("/").some(s=>s===".." || s.toLowerCase()===".git") || p.offset<0)
            return fail("目录或偏移无效。")
        const rows=workspace.directoryEntries(dir)
        return {items:rows.slice(p.offset,p.offset+100),total:rows.length,limit:1000}
    },true)
    for(const action of ["open","preview","pin","close"])
        add("files."+action,"按工作区相对路径操作文件页签，关闭时保留未保存内容。",{path:"string"},p=>{
            if((action==="open" || action==="preview") && !workspace.availableFile(p.path))
                return fail("目标文件不可用。")
            if(action==="open")workspace.openWorkspaceFile(p.path)
            else if(action==="preview")workspace.previewWorkspaceFile(p.path)
            else {
                if(workspace.activePath!==p.path)return fail("当前页签已变化。")
                if(action==="pin")workspace.pinTab(workspace.activeTab)
                else {
                    if(workspace.document && workspace.document.state!==0)return fail("文件有未保存修改。")
                    workspace.closeTab(workspace.activeTab)
                }
            }
            if((action==="close") === (workspace.activePath===p.path))return fail(workspace.error || "页签操作未完成。")
            return status()
        })
    add("files.refresh","刷新当前目录树。",{},()=>{workspace.refresh();return status()})
    function file(name,description,fields,call,read=true) {
        add(name,description,Object.assign({path:"string"},fields),p=>workspace.activePath===p.path ?
            call(p) : fail("请先打开目标文件。"),read)
    }
    file("editor.status","查看当前文档状态、格式和编辑能力。",{},()=>{
        const d=workspace.document
        return {editable:!!d?.editable,state:d?.state,large:!!d?.largeFile,undo:!!d?.undoAvailable,redo:!!d?.redoAvailable,language:workspace.language}
    })
    file("viewers.info","查看当前文件查看器类型及结构信息。",{},()=>({
        kind:workspace.viewer.kind,tableRows:workspace.tableDocument?.rowCount,cellCount:workspace.notebookDocument?.cellCount,
        pages:workspace.pdfAnnotations?.pageCount,image:workspace.imageInfo
    }))
    file("table.cell","读取表格单元格，行列从 0 开始。",{row:"integer",column:"integer"},p=>{
        const d=workspace.tableDocument
        if(!d || p.row<0 || p.row>=d.rowCount || p.column<0 || p.column>=d.columnCount)return fail("表格单元格不可用。")
        return {value:d.cellValue(p.row,p.column),instance:identify(d),revision:d.revision}
    })
    file("notebook.cell","读取指定 Notebook 单元，索引从 0 开始。",{index:"integer"},p=>{
        const d=workspace.notebookDocument
        if(!d || p.index<0 || p.index>=d.cellCount)return fail("Notebook 单元不可用。")
        return {kind:d.cellKind(p.index),source:d.cellSource(p.index),instance:identify(d),revision:d.revision}
    })
    file("pdf.annotations","查看 PDF 批注和版本。",{},()=>{
        const d=workspace.pdfAnnotations
        return d ? {instance:identify(d),revision:d.revision,items:d.annotations.slice(0,100)} : fail("当前不是 PDF。")
    })
    file("language.status","查询当前文件语言服务状态和诊断。",{},()=>{
        const d=workspace.document?.languageService
        return d ? {state:d.state,language:d.language,diagnostics:d.diagnostics.slice(0,100)} : fail("当前文档无语言服务。")
    })
    // 专用查看器沿用原有乐观并发检查，调用者只能修改正在查看的文件。
    function edit(name, description, fields, get, apply) {
        file(name,description,Object.assign({instance:"string",revision:"integer"},fields),p=>{
            const d=get()
            if(!workspace.availableFile(p.path) || !d?.editable || identify(d)!==p.instance || d.revision!==p.revision)
                return fail("文档不可编辑或版本已变化。")
            return apply(d,p) ? {accepted:true} : fail(d.error || "文档修改未完成。")
        },false)
    }
    edit("table.edit","编辑表格单元格，行列从 0 开始。",{row:"integer",column:"integer",value:"string"},
         ()=>workspace.tableDocument,(d,p)=>d.editCell(p.row,p.column,p.value,p.revision))
    edit("notebook.edit","更新 Notebook 单元，不执行内核。",{index:"integer",source:"string"},
         ()=>workspace.notebookDocument,(d,p)=>p.index>=0 && p.index<d.cellCount &&
             d.editCell(p.index,d.cellKind(p.index),p.source,p.revision))
    edit("pdf.edit","修改指定 PDF 批注。",{id:"string",text:"string"},
         ()=>workspace.pdfAnnotations,(d,p)=>d.edit(p.id,p.text,p.revision))
    for(const action of ["definition","complete"])
        file("language."+action,"向已连接的语言服务请求"+(action==="definition"?"定义":"补全")+"。",{cursor:"integer"},p=>{
            const d=workspace.document?.languageService
            if(!d || p.cursor<0 || p.cursor>workspace.source.length)return fail("语言服务或文档位置不可用。")
            d[action](p.cursor)
            return d.message ? fail(d.message) : {requested:true,state:d.state}
        },false)
    file("language.results","读取定义和补全结果。",{},()=>{
        const d=workspace.document?.languageService
        return d ? {state:d.state,locations:d.locations.slice(0,50),completions:d.completions.slice(0,50)} : fail("语言服务不可用。")
    })
    add("git.open","打开当前工作区差异视图。",{},()=>panel.openChanges())
    add("git.changes","查看已打开的差异视图。",{},()=>panel.readChanges(),true)
    return commands
}
