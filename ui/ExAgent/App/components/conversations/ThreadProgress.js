.pragma library

// 调度记录包含传递依赖。按实际派发分层，不把模板里未命中的分支算进进度。
// 只在相邻两层完整汇合或分叉时画连线，复杂分支交给完整流程图展示。
function layers(tasks) {
    const ids = new Set(tasks.map(t => t.id))
    const successors = new Map(), counts = new Map()
    for (const t of tasks) {
        const parents = new Set((t.dependencies || []).filter(id => ids.has(id)))
        counts.set(t.id, parents.size)
        for (const id of parents) {
            if (!successors.has(id)) successors.set(id, [])
            successors.get(id).push(t)
        }
    }
    const levels = []
    let ready = tasks.filter(t => !counts.get(t.id))
    let seen = 0
    while (ready.length) {
        const previous = levels.length ? levels[levels.length - 1].tasks : []
        const linked = previous.length > 0 && previous.length <= 2 && ready.length <= 2 &&
            (previous.length === 1 || ready.length === 1) &&
            ready.every(t => previous.every(p => t.dependencies.includes(p.id)))
        levels.push({tasks:ready, separate:!!previous.length, upstream: linked ? previous.length : 0})
        seen += ready.length
        const next = []
        for (const row of ready) {
            for (const t of successors.get(row.id) || []) {
                counts.set(t.id, counts.get(t.id) - 1)
                if (!counts.get(t.id)) next.push(t)
            }
        }
        ready = next
    }
    // 历史数据依赖异常时只列任务，不推断连接。
    return seen === tasks.length ? levels : [{tasks, upstream:0}]
}

// 同一员工可参与多轮，按任务逐项展示。待审批和等待外部条件的节点不能计为正在执行。
function project(delivery, waits, theme, waitLabel, tr) {
    const batch = delivery.batch
    const rows = delivery.rows
    const byId = new Map(rows.map(t => [t.id, t]))
    const live = batch.state === 1
    const queue = ["排队中", "等待前置任务", "员工会话占用", "实例并发已满", "等待会话就绪", "准备独立目录", "工作区占用", "等待执行名额"]
    const good = theme.success
    return rows.map(t => {
        const token = waits.get(t.id)
        const reason = live ? token?.wait || (batch.waitingTask === t.id ? batch.waitingReason : 0) : 0
        const approval = live && t.state === 3 && (t.signal === 1 || token?.approvalPending === 1)
        const parents = (t.dependencies || []).map(id => byId.get(id)).filter(Boolean)
        const pending = parents.filter(p => p.state !== 4)
        const inflight = t.state === 2 || t.state === 3
        // 遥测中的重复、循环和长时间无响应只是预警，审批及等待才暂停执行计数。
        const running = live && t.state === 3 && t.hasRun === 1 && !reason && !approval && !t.engineWait && t.treeState !== 3
        let label = delivery.status(t)
        const failed = t.state === 5 || t.treeState === 3
        let ink = failed ? theme.danger : t.signal || t.state === 7 || t.state === 8 ? theme.warning :
            running ? theme.accent : t.state === 4 ? good : theme.secondary
        if (!live && (inflight || t.state === 1)) {
            label = tr(batch.state === 6 ? "正在停止" : batch.state === 2 ? "已暂停" : "待核对")
        } else if (approval || reason) {
            label = tr(approval ? "等待工具审批" : waitLabel(reason))
            ink = theme.warning
        } else if (live && t.engineWait) {
            label = t.engineWait
            ink = theme.warning
        } else if (t.state === 1) {
            label = tr(queue[token?.queueReason || (pending.length ? 1 : 0)] || queue[0])
        } else if (t.state === 3 && t.hasRun !== 1 && !t.signal) {
            label = tr("待核对")
        } else if (t.state === 4 && t.treeState !== 3 && batch.deliveryTask === t.id) {
            label = tr(({1:"验收通过", 2:"需要返工", 3:"验证证据不足"})[batch.deliveryDecision] || "已完成")
            if (batch.deliveryDecision === 2 || batch.deliveryDecision === 3) ink = theme.warning
        }
        const person = delivery.name(t)
        const title = delivery.taskLabel(t)
        const depends = pending.length && t.state === 1 && (!token?.queueReason || token.queueReason === 1)
            ? pending.map(p => delivery.taskLabel(p)).join("、") : ""
        // 只允许跳转到本批任务，其他项目的占用仅显示原因。
        const queued = live && t.state === 1 && !reason
        const owner = queued && token?.blockedByTask !== t.id ? byId.get(token?.blockedByTask) : null
        const blocker = owner?.id || ""
        const hint = approval ? "打开员工会话处理工具审批" :
            reason === 1 ? "等待同版新证据，不重复派发" :
            reason === 2 ? "等待环境恢复" : reason === 3 ? "在原询问中补充信息" :
            queued ? ["", "前置完成后自动继续", "会话空闲后自动继续", "名额释放后自动继续",
                "核对会话配置", "等待目录准备完成", "目录释放后自动继续", "等待租约释放"][token?.queueReason] : ""
        const nextStep = [hint ? tr(hint) : "", owner && !depends ? delivery.taskLabel(owner) : ""].filter(Boolean).join(" · ")
        return {id:t.id, dependencies:t.dependencies, person, title, label, ink, running, blocker, nextStep,
            approval, depends, state:t.state, task:t, caption:[person,title,label,depends].filter(Boolean).join(" · ")}
    })
}
