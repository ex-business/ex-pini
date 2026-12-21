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
