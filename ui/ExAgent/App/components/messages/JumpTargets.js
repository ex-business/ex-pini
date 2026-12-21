// 仅使用目录与运行标识导航，同名工作树和同名会话通过副标题区分。
function collect(projectRows, activeRows, terminalRows, terminalTabs) {
    const projects = new Map(), paths = new Map(), results = []
    for (const r of projectRows) {
        if (r.kind === 1) projects.set(r.project, r.title)
        else if (r.kind === 2) paths.set(r.workspace, r.path)
    }
    for (const r of activeRows.concat(terminalRows)) {
        if (r.pending) results.push({title:r.title, detail:r.workspace, pending:true, session:r.session,
            run:r.run, token:r.token, terminal:r.terminal, type:"等待处理"})
    }
    for (const r of projectRows) {
        if (r.kind < 1 || r.kind > 3) continue
        let detail = projects.get(r.project) || ""
        if (r.kind !== 1 && paths.has(r.workspace)) detail += " · " + paths.get(r.workspace)
        results.push({title:r.title, detail:detail, project:r.project, workspace:r.workspace, session:r.session,
            type:["","项目","工作树","会话"][r.kind]})
    }
    for (const t of terminalTabs)
        results.push({title:t.title, detail:t.cwd, terminal:t.id, type:"终端"})
    return results
}
function filter(rows, query) {
    const terms=query.trim().toLowerCase().split(/\s+/).filter(Boolean)
    const first=[], rest=[]
    for (const row of rows) {
        const title=row.title.toLowerCase(), detail=(row.detail || "").toLowerCase()
        if (!terms.every(term => (title+" "+detail+" "+row.type+" "+(row.searchType || "").toLowerCase()).includes(term))) continue
        const bucket=terms.every(term=>title.includes(term)) ? first : rest
        if (bucket.length<80) bucket.push(row)
    }
    return first.concat(rest).slice(0,80)
}

// 团队与成员只提供配置导航；不把搜索命中转换成执行授权。
function collectTeams(data) {
    const teams=new Map((data.teams || []).map(t => [t.id,t.name]))
    const positions=new Map((data.positions || []).map(p => [p.id,p.name]))
    return (data.teams || []).map(t => ({title:t.name,detail:"",team:t.id,type:"团队"}))
        .concat((data.members || []).map(m => ({title:m.name,detail:(teams.get(m.teamId)||"")+" · "+(positions.get(m.positionId)||""),team:m.teamId,member:m.id,type:"成员"})))
}
