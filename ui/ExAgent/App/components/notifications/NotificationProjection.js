.pragma library

// 只生成展示索引，不复制待办、不修改已读状态。按会话与运行的组合键回溯当时的员工。
function project(entries, contexts, rows, requests, agent, center, terminalRows) {
    const sessions = new Map(), projects = new Map(), decisions = new Map(), finished = new Set()
    for (const row of rows) {
        if (row.session) sessions.set(row.session, row)
        else if (row.kind === 1 && row.project) projects.set(row.project, row.title)
    }
    for (const request of requests || []) decisions.set(request.id, request)
    for (const entry of entries) {
        if (entry.session && entry.category !== 1) finished.add(entry.session + "/" + entry.run)
    }
    // 普通审批只计入当前可操作的队首请求。关闭结果提醒或撤回请求后，旧通知仍可回看。
    const approvals = new Map()
    if (agent && agent.pendingApprovalCount > 0) {
        for (const row of agent.workspaceActivity(true)) approvals.set(row.session + "/" + row.run, row.token)
    }
    // 终端没有会话和运行编号。按真实输入所有权与终端 ID 匹配，只让最新一条提醒参与计数。
    const waiting = new Set()
    for (const row of terminalRows || []) {
        if (row.terminal && row.pending > 0) waiting.add(row.terminal)
    }
    const projected = []
    for (const entry of entries) {
        const participation = entry.participationLevel !== undefined
        const key = entry.session + "/" + entry.run
        // 人工请求须命中当前授权的精确归属，不能回退到同会话的其他员工。
        const owner = contexts[key] || (participation ? {} : contexts[entry.session]) || {}
        const request = participation ? decisions.get(entry.run) : null
        if (participation && (!request || owner.requestId !== entry.run)) continue
        const sessionId = (participation && owner.requestSession) || entry.session
        const session = sessions.get(sessionId)
        if (owner.hidden || (entry.session && !session)) continue
        if (owner.project && session?.project !== owner.project) continue
        const projectId = owner.project || session?.project || entry.project || ""
        // 等待用户回复与打开过消息是两个维度，过期、排队和已处理不能算作待参与。
        const pending = entry.category === 1 && (request ? !!owner.pending :
            entry.session ? approvals.has(key) && center.matchesRequest(entry, approvals.get(key)) :
            waiting.delete(entry.terminal))
        projected.push(Object.assign({}, entry, {
            session: sessionId, requestId: request?.id || "",
            title: request && owner.handled && request.title ? request.title : entry.title,
            employeeId: owner.member || "", employeeName: owner.name || "",
            projectId: projectId, projectTitle: projects.get(projectId) || "",
            sessionTitle: session?.title || "", pending: pending,
            handled: request ? !!owner.handled : entry.category === 1 && finished.has(key)
        }))
    }
    return projected
}

function matches(row, filter) {
    return filter === 0 || (filter === 1 && row.pending) || (filter === 2 && !row.read) ||
           (filter === 3 && row.read) || (filter === 4 && row.handled)
}

function group(entries) {
    const groups = new Map()
    for (const row of entries) {
        let item = groups.get(row.employeeId)
        if (!item) {
            item = {id: row.employeeId, name: row.employeeName, latest: row, unread: 0, pending: new Set()}
            groups.set(item.id, item)
        }
        if (!row.read) item.unread++
        // 同一请求的多次提醒只计一个待参与事项。
        if (row.pending) item.pending.add(row.requestId || (row.terminal ? "terminal/" + row.terminal : row.session + "/" + row.run))
    }
    return Array.from(groups.values(), g => ({
        id: g.id, name: g.name, latest: g.latest, unread: g.unread, pending: g.pending.size
    }))
}
