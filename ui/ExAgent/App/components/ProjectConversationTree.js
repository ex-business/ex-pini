.pragma library
.import "RequirementConversationPresentation.js" as Presentation

// 导航只投影当前项目的会话，不创建任务。审核和验收分别取本修订的最后一轮。
function rows(data, project, requirements, groups, depth, kind, tr) {
    const result = []
    const lookup = Presentation.index(data, project)
    const flows = new Map(), jobs = new Map()
    for (const flow of data.requirementFlows || [])
        flows.set(flow.requirement + "/" + flow.revision, flow)
    for (const group of groups) {
        if (!group.requirement) continue
        if (!jobs.has(group.requirement)) jobs.set(group.requirement, [])
        jobs.get(group.requirement).push(group)
    }
    function row(title, key, extra) {
        return Object.assign({ kind, project, workspace: "", depth, navigationKey: key, title, conversationLeaf: true }, extra)
    }
    result.push(row(tr("项目主会话"), "home/" + project, { projectHome: true }))
    for (const req of requirements) {
        const flow = flows.get(req.id + "/" + req.revision)
        const entries = jobs.get(req.id) || []
        const children = []
        const history = []
        const historyKey = "history/" + req.id
        function step(task, title, iconName, compactTitle) {
            if (!task?.id || !task.run || !task.executionSnapshot?.member || !lookup.bindings.has(task.binding)) return
            children.push(row(title, "step/" + task.id, {
                iconName, compactTitle, depth: depth + 1, parentNavigationKey: req.id, stepId: task.id, taskWorkflow: task.workflow
            }))
        }
        step(Presentation.stage(lookup, flow?.planning?.slice(-1)[0], "review"), tr("审核会话"), "review")
        for (const group of entries) {
            const before = children.length
            // 同一交付任务的开发与测试可能在不同员工会话中，跳转时固定到具体回合。
            for (const task of group.tasks) {
                const key = task.plan?.key
                // 自定义岗位（例如 UI 设计）沿用实际任职名，不按需求标题推断员工。
                const label = task.role && task.role !== task.title
                    ? tr("%1会话").replace("%1", () => task.role)
                    : key === "validation" ? tr("测试会话")
                    : key === "development" ? tr("开发会话") : task.role || task.title || group.title
                const prefix = group.requirementVersion && group.requirementVersion !== req.revision
                    ? "v" + group.requirementVersion + " · " : ""
                // 使用任务阶段与岗位标识图形，不解析会话标题，也不影响路由。
                const iconName = key === "validation" ? "testing"
                    : /^(UI|UX|界面设计|视觉设计|产品设计)/i.test(task.role || "") ? "design"
                    : key === "development" ? "code" : "chat"
                // 保留完整标题用于搜索和辅助功能，树中省略重复的需求名。
                const suffix = label !== group.title ? " · " + group.title : ""
                const short = group.title === req.name || group.title === task.role ? "" : suffix
                step(task, prefix + label + suffix, iconName, prefix + label + short)
            }
            // 旧记录缺少冻结身份时保留执行详情，不用当前任职推断历史员工。
            if (children.length === before || group.tasks.some(t => t.run && !t.executionSnapshot?.member))
                children.push(row(group.title, group.id, { depth: depth + 1, parentNavigationKey: req.id,
                    taskWorkflow: group.id, taskWorkspace: group.tasks[0]?.workspace || "" }))
            // 按冻结的需求版本分组，未知版本仍在原位置。历史项沿用原任务路由。
            if (group.requirementVersion && Number(group.requirementVersion) < Number(req.revision)) {
                for (const item of children.splice(before))
                    history.push(Object.assign(item, { historyKey, depth: depth + 2 }))
            }
        }
        // 同一版本可能有多次同岗位交付，按当前列表顺序区分同名入口，不合并执行记录。
        const duplicates = new Map()
        for (const item of children.concat(history)) {
            if (!item.compactTitle) continue
            const name = item.compactTitle
            if (!duplicates.has(name)) duplicates.set(name, [])
            duplicates.get(name).push(item)
        }
        for (const list of duplicates.values()) {
            if (list.length < 2) continue
            list.forEach((item, i) => {
                const suffix = " · " + (i + 1)
                item.compactTitle += suffix
                item.title += suffix
            })
        }
        if (history.length) {
            children.push(row(tr("历史版本"), historyKey, {
                historySection: true, parentNavigationKey: req.id, depth: depth + 1,
                initiallyClosed: true, conversationLeaf: false
            }))
            for (const item of history) children.push(item)
        }
        result.push(row(requirements.length === 1 ? tr("需求与计划") : req.name, req.id, {
            requirementId: req.id, conversationLeaf: !children.length, searchTitle: req.name,
            initiallyClosed: requirements.length > 1
        }))
        for (const item of children) result.push(item)
        const final = Presentation.stage(lookup, flow?.acceptance?.slice(-1)[0]?.workflow, "acceptance")
        if (final?.id && final.run && lookup.bindings.has(final.binding))
            result.push(row(requirements.length === 1 ? tr("整体验收会话") : tr("整体验收") + " · " + req.name,
                "step/" + final.id, { stepId: final.id, taskWorkflow: final.workflow, iconName: "acceptance", acceptance: true }))
    }
    return result
}
