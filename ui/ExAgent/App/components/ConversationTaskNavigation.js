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
    return { session: result.session, task: task.id }
}
