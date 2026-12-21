.pragma library
.import "TeamWorkflowPresentation.js" as Workflow
.import "ProjectTaskPresentation.js" as Project

// 只投影界面。数字沿用 RequirementPhase、RequirementFlowState 和任务账本的契约。
const phases = ["流程草稿", "需求分析", "任务分解", "审核中", "开发实现", "测试验证",
                "待需求验收", "需求已完成", "流程已阻塞", "流程已暂停", "流程已取消"]
const taskState = { pending: 0, queued: 1, dispatching: 2, running: 3, done: 4,
                    failed: 5, cancelled: 6, unknown: 7, blocked: 8 }
const flowState = { draft: 0, active: 1, paused: 2, cancelled: 3, done: 4, blocked: 5 }
const decision = { pending: 0, passed: 1, rework: 2, missing: 3 }

function index(data, project) {
    const workflows = new Map(), bindings = new Map()
    for (const b of data.bindings || [])
        if (b.project === project && b.session) bindings.set(b.id, b)
    for (const task of data.tasks || []) {
        if (task.project !== project || !task.workflow) continue
        if (!workflows.has(task.workflow)) workflows.set(task.workflow, [])
        workflows.get(task.workflow).push(task)
    }
    return { workflows, bindings }
}

function stage(lookup, workflow, key) {
    return (lookup.workflows.get(workflow) || []).find(t => t.plan?.key === key)
}

// 任务名代表一组步骤。优先找正在处理或需人工介入的一步，展示和点击复用同一 ID。
function currentStep(steps, delivery) {
    const s = taskState
    return steps.find(t => t.state === s.running || t.state === s.dispatching)
        || steps.find(t => t.state === s.unknown || t.state === s.failed)
        || steps.find(t => t.state === s.done && t.kind === 2 && t.reviewDecision !== decision.passed)
        || steps.find(t => t.state === s.queued)
        || steps.find(t => t.state === s.blocked)
        || steps.find(t => t.state === s.pending)
        || steps.find(t => t.state === s.cancelled)
        // 验证即便未产出合法结果也要停留在该步骤，不能回退到有正文的开发步骤。
        || (delivery && steps.find(t => t.state === s.done && t.plan?.key === "validation"))
        || Project.preferredStep(steps)
}

function join(parts) { return parts.filter(Boolean).join(" · ") }

function caption(task, flow, tr) {
    const key = task.plan?.key
    const s = taskState
    if (task.state === s.pending || task.state === s.queued) {
        if (flow.state === flowState.paused || flow.state === flowState.cancelled ||
                flow.state === flowState.blocked) return tr(phases[flow.phase])
        if (flow.state === flowState.draft) return tr("等待启动")
        if (task.state === s.pending) {
            if (key === "review") return tr("等待任务分解")
            if (key === "decomposition") return tr("等待需求分析")
            if (key === "development" && flow.deliveryConsent === 0) return tr("待确认实施")
        }
    }
    if (task.state === s.running && key === "review") return tr("审核中")
    if (task.state === s.done && task.kind === 2) {
        // 旧轮次使用自己的评分。AI 达标、人工放行和退回是三种不同的结果。
        const verdict = flow.stepVerdicts?.[task.id]
        const scored = Number.isInteger(verdict?.score)
        const returned = task.reviewDecision === decision.rework || verdict?.decision === decision.rework
                      || (scored && verdict.score < flow.minScore)
        const status = returned ? "需返工" : verdict && !scored ? "待核对"
                     : task.reviewDecision === decision.passed ? "已通过" : "待人工放行"
        return join([tr(status), scored ? verdict.score + "/100" : ""])
    }
    if (task.state === s.done && (key === "validation" || key === "acceptance") && flow.id) {
        const outcome = flow.stepVerdicts?.[task.id]?.decision
        const status = outcome === decision.passed ? "已通过" : outcome === decision.rework ? "需返工"
                     : outcome === decision.missing ? "验证证据不足" : "待核对"
        if (key === "validation") return join([tr("测试验证"), tr(status)])
        if (outcome !== decision.passed) return tr(status)
        if (flow.state === flowState.done) return tr("已验收")
        if (flow.state === flowState.cancelled || flow.state === flowState.paused) return tr(phases[flow.phase])
        return tr(flow.acceptanceReady ? "待人工确认" : "等待任务完成")
    }
    const label = key === "development" ? "开发实现" : key === "validation" ? "测试验证" : ""
    return join([label && tr(label), tr(Workflow.taskState(task.state))])
}

function previewAvailable(flow) {
    return !!flow.id && !flow.jobs?.length && flow.stages?.[1]?.state === taskState.done
        && flow.stages[2]?.reviewDecision !== decision.rework && flow.state !== flowState.cancelled
        && flow.verdict?.decision !== decision.rework && !(flow.verdict?.score < flow.minScore)
}

// 仅强调在途、异常、待确认和返工，普通历史保持次要色。
function needsAttention(task, flow) {
    if (!task) return false
    const s = taskState
    if (task.state !== s.done) return [s.running, s.dispatching, s.failed, s.unknown, s.blocked].includes(task.state)
    if (task.kind === 2 && task.reviewDecision !== decision.passed) return true
    if (task.plan?.key === "acceptance" && flow.state !== flowState.done) return true
    const verdict = flow.stepVerdicts?.[task.id]
    return !!verdict && verdict.decision !== decision.passed
}

function mainCaption(flow, revision, tr) {
    if (!revision) return tr("需求讨论")
    const count = flow.jobs?.length || 0
    const phase = flow.phase === 3 && flow.stages?.[2]?.id
            ? caption(flow.stages[2], flow, tr) : tr(phases[flow.phase] || "需求讨论")
    return join([phase, count ? flow.complete + "/" + count : "", "v" + revision])
}

function rows(data, project, requirement, revision, flow, titles, names, selected, expanded, tr, assignments) {
    const lookup = index(data, project)
    const items = []
    function add(title, task, state, current) {
        const binding = lookup.bindings.get(task?.binding)
        const name = names.get(task?.executionSnapshot?.member)
        items.push({ title, person: name, status: state, subtitle: join([state, name]), current: !!current,
                     task: task?.id || "", workflow: task?.workflow || "", emphasized: needsAttention(task, flow),
                     acceptance: task?.plan?.key === "acceptance", linked: !!binding && !!task?.run })
    }

    const stages = flow.stages || []
    for (let i = 0; i < 3; i++) {
        const task = stages[i]
        if (!task?.id || task.project !== project) continue
        if (i < 2 && !expanded && selected !== task.id && flow.phase !== i + 1 &&
                task.state !== taskState.failed && task.state !== taskState.unknown) continue
        add(tr(["需求分析", "任务分解", "计划审核"][i]), task, caption(task, flow, tr), selected === task.id)
    }
    for (const title of titles) {
        const waiting = flow.state === flowState.active ? "等待计划通过" : phases[flow.phase]
        add(title, null, tr(waiting))
    }
    for (const record of data.projectTasks || []) {
        if (record.project !== project || record.requirement !== requirement || record.requirementVersion !== revision) continue
        const steps = lookup.workflows.get(record.current) || []
        // 手工关联的独立任务不继承需求编排的暂停或放行状态。
        const owned = (flow.jobs || []).some(job => job.attempts?.includes(record.current))
        // 分工按本轮实际执行人展示各环节。原关联列表仍只定位当前步骤。
        if (assignments && steps.length) {
            for (const step of steps)
                add(record.name, step, caption(step, owned ? flow : {}, tr), step.id === selected)
            continue
        }
        const task = currentStep(steps, owned)
        const summary = task.id ? caption(task, owned ? flow : {}, tr) : tr("原会话当前不可用")
        add(record.name, task, summary, steps.some(t => t.id === selected))
    }
    const finalTask = stages[3]
    if (finalTask?.id && finalTask.project === project)
        add(tr("整体验收"), finalTask, caption(finalTask, flow, tr), selected === finalTask.id)
    else if (flow.id)
        add(tr("整体验收"), null, tr(flow.phase >= 6 ? phases[flow.phase] : "等待任务完成"))
    return items
}

// 只看当前需求修订和各任务最后一轮，历史故障及已被替代的验收不参与当前提示。
function progress(data, project, flow, names, tr) {
    const jobs = flow.jobs || []
    const state = flow.state
    const phase = tr(phases[flow.phase] || "需求讨论")
    if (state === flowState.done || state === flowState.cancelled ||
        state === flowState.paused || state === flowState.draft)
        return { text: phase }
    const lookup = index(data, project)
    const stages = flow.stages || []
    const blocked = state === flowState.blocked
    const retry = flow.recovery?.steps || []
    let task, title = "", note = ""
    if (!jobs.length) {
        task = stages.find(t => t.id && t.state !== taskState.done) || stages[2]
        title = task?.title || phase
    } else if (flow.deliveryConsent === 0 && !blocked) {
        return { text: tr("待确认实施"), attention: true, decisionNeeded: true }
    } else if (flow.complete === jobs.length) {
        task = stages[3]
        title = tr("整体验收")
        if (flow.acceptanceReady && !blocked) return { text: join([title, tr("待人工确认")]), attention: true, decisionNeeded: true }
    } else {
        const current = jobs.map(job => {
            const steps = lookup.workflows.get(job.attempts[job.attempts.length - 1]) || []
            return { title: job.title, task: currentStep(steps,true) }
        }).filter(row => row.task?.id)
        // 同时运行时优先显示需要人介入的一项，再显示执行中和排队中的员工。
        const focus = current.find(r => retry.includes(r.task.id) || [taskState.failed,taskState.unknown,taskState.blocked].includes(r.task.state))
            || current.find(r => [taskState.dispatching,taskState.running].includes(r.task.state))
            || current.find(r => r.task.state === taskState.queued)
            || current.find(r => flow.stepVerdicts?.[r.task.id]?.decision !== decision.passed)
        task = focus?.task
        title = focus?.title || phase
    }
    if (blocked) note = flow.detail ? tr(flow.detail) : phase
    else if (task?.id) note = caption(task, flow, tr)
    const member = task?.project === project ? names.get(task.binding) : ""
    const review = flow.stepVerdicts?.[task?.id]
    const waiting = !blocked && task?.kind === 2 && task.state === taskState.done &&
        task.reviewDecision === decision.pending && review?.decision === decision.passed && review.score >= flow.minScore
    return { text: join([member, title, note === title ? "" : note]), attention: blocked || waiting, decisionNeeded: waiting }
}
