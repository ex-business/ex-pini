.pragma library
.import "ProjectTaskPresentation.js" as Tasks

// 只解析既有任务会话。沿用项目任务的阶段选择和员工读取授权，不创建或重放任务。
function resolve(runtime, project, workflow, taskId) {
    const rows = (runtime.data.tasks || []).filter(t => t.project === project && t.workflow === workflow)
    const task = taskId ? rows.find(t => t.id === taskId) : Tasks.preferredStep(rows)
    if (!task?.id) return { error: "原会话当前不可用" }
    const binding = (runtime.data.bindings || []).find(b => b.id === task.binding && b.project === project)
    if (!binding) return { error: "原会话当前不可用" }
    const owner = runtime.employeeNotificationContexts()[binding.session + "/" + (task.run || "")]
    if (!owner?.member || owner.project !== project) return { error: "原会话当前不可用" }
    const result = runtime.employeeTaskDetails(owner.member, task.id, "")
    if (result.error || result.conversationError || !result.session)
        return { error: result.error || result.conversationError || "原会话当前不可用" }
    return { session: result.session, task: task.id, anchor: anchorFor(result) }
}

function anchorFor(result) {
    // 同一员工会话可能包含多个任务。用已授权的原始回合首条消息定位，不按标题和时间猜。
    const first = result.conversation?.items?.[0]
    return first?.id && Number.isInteger(first.position)
        ? { session: result.session, message: first.id, position: first.position } : null
}

// 通知必须命中原执行批次，不能用同一会话最后一次执行代替。授权复用员工详情。
function forNotice(runtime, row) {
    if (!row.employeeId || !row.run || !row.session) return null
    const task = (runtime.data.tasks || []).find(t => t.run === row.run && t.project === row.projectId)
    if (!task) return null
    const result = runtime.employeeTaskDetails(row.employeeId, task.id, "")
    if (result.error || result.conversationError || result.session !== row.session) return null
    return { task: task.id, anchor: anchorFor(result) }
}
