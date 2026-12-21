.pragma library

// 一次汇总导航展示；项目授权仍由原有模块判断，不能从卡片状态推导权限。
function build(configuration, projectRows) {
    const projects = Object.create(null), index = Object.create(null)
    for (const p of projectRows) projects[p.project] = p
    const teams = (configuration.teams || []).map(t => ({id:t.id, name:t.name, positionCount:0, memberCount:0, projects:[], projectIndex:Object.create(null)}))
    for (const t of teams) index[t.id] = t
    for (const p of configuration.positions || []) if (index[p.teamId]) index[p.teamId].positionCount++
    for (const m of configuration.members || []) if (index[m.teamId]) index[m.teamId].memberCount++
    for (const b of configuration.bindings || []) {
        const team = index[b.teamId]
        if (!team) continue
        const existing = team.projectIndex[b.projectId]
        if (existing) { if (b.state === 1) existing.state = 1; continue }
        const project = projects[b.projectId]
        const row = {id:b.projectId, name:project ? project.title : "", available:!!project, state:b.state}
        team.projectIndex[b.projectId] = row; team.projects.push(row)
    }
    return teams
}
function scoped(teams, scope, project) {
    return teams.filter(t => scope === 0 || t.projects.some(p => p.id === project))
}
function search(teams, query) {
    const needle = query.trim().toLowerCase()
    return needle ? teams.filter(t => t.name.toLowerCase().includes(needle) || t.projects.some(p => p.name.toLowerCase().includes(needle))) : teams
}
