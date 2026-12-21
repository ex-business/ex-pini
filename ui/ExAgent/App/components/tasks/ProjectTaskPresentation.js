.pragma library

// 仅投影既有账本，不迁移任务、不合并批次，也不改变审批与派发规则。
function index(rows) {
    const result = {};
    for (const row of rows || []) result[row.id] = row;
    return result;
}
function build(data, configuration, project) {
    const bindings = index(data.bindings), assignments = index(configuration.assignments);
    const members = index(configuration.members), positions = index(configuration.positions);
    const grades = index(configuration.grades), groups = {};
    const planning = new Set();
    for (const flow of data.requirementFlows || []) {
        for (const workflow of flow.planning || []) planning.add(workflow);
        for (const round of flow.acceptance || []) planning.add(round.workflow);
    }
    for (const task of data.tasks || []) {
        if (planning.has(task.workflow)) continue;
        if (task.project !== project) continue;
        const binding = bindings[task.binding] || {};
        const assignment = assignments[binding.assignment] || {};
        const member = members[assignment.memberId] || {};
        const position = positions[member.positionId] || {};
        const grade = grades[member.gradeId] || {};
        const group = groups[task.workflow] || (groups[task.workflow] = {
            id: task.workflow, project: project, title: (task.plan?.goal || task.title || "").split("\n")[0],
            createdAt: task.createdAt || "", updatedAt: "", tasks: [], complete: 0
        });
        group.tasks.push(Object.assign({}, task, {role: position.name || task.title,
            session: binding.session || "", model: task.executionSnapshot?.model || grade.model || ""}));
        if (task.state === 4) ++group.complete;
        if ((task.updatedAt || "") > group.updatedAt) group.updatedAt = task.updatedAt;
    }
    const claimed = new Set(), organized = [];
    // 只接受宿主保存的显式归属，不按相同标题或相同会话猜测任务关系。
    for (const record of data.projectTasks || []) {
        if (record.project !== project) continue;
        const attempts = (record.workflows || []).map(id => groups[id]).filter(Boolean);
        const current = groups[record.current];
        if (!current) continue;
        for (const attempt of attempts) claimed.add(attempt.id);
        const errors = [];
        for (const attempt of attempts)
            for (const step of attempt.tasks) if (step.state === 5 || step.state === 7) errors.push(step);
        organized.push(Object.assign({}, current, {logicalId:record.id, requirement:record.requirement || "", requirementVersion:record.requirementVersion || 0, title:record.name, attempts:attempts, errors:errors}));
    }
    for (const group of Object.values(groups)) if (!claimed.has(group.id))
        organized.push(Object.assign({}, group, {attempts:[group], errors:group.tasks.filter(t => t.state === 5 || t.state === 7)}));
    return organized.sort((a,b) => b.createdAt.localeCompare(a.createdAt) || a.id.localeCompare(b.id));
}
function choices(data, configuration, project, projectRows) {
    const assignments = index(configuration.assignments), members = index(configuration.members);
    const positions = index(configuration.positions), teams = index(configuration.teams), grades = index(configuration.grades);
    return (data.bindings || []).filter(b => b.project === project && b.state === 1).map(b => {
        const assignment = assignments[b.assignment] || {}, member = members[assignment.memberId] || {};
        const position = positions[member.positionId] || {}, grade = grades[member.gradeId] || {};
        const workspace = (projectRows || []).find(r => r.workspace === b.workspace && r.kind === 2) || {};
        return {id:b.id, assignment:b.assignment, workspace:b.workspace, workspaceName:workspace.launch?.name || workspace.title || b.workspace.slice(0,8), teamName:teams[member.teamId]?.name || "", team:member.teamId || "",
            role:position.name || "", name:[position.name, teams[member.teamId]?.name, grade.model].filter(Boolean).join(" · ")};
    });
}
function historical(group) {
    if (group.logicalId) return false;
    const tasks = group.tasks || [];
    const ended = tasks.length > 0 && tasks.every(t => t.state >= 4 && t.state !== 7);
    return ended && (tasks.some(t => t.kind === 2 && t.reviewDecision === 2)
                    || tasks.every(t => t.state === 6 || t.state === 8));
}

function preferredStep(tasks) {
    const active = tasks.find(t => t.state === 2 || t.state === 3 || t.state === 7);
    if (active) return active;
    const review = tasks.find(t => t.kind === 2 && t.state === 4 && t.reviewDecision === 0);
    if (review) return review;
    for (let i = tasks.length - 1; i >= 0; --i) if (tasks[i].result) return tasks[i];
    return tasks[0] || {};
}

// 需求是显式实体；旧任务保留在未关联分区，不用标题猜测归属。
function requirements(data, project) {
    return (data.requirements || []).filter(r => r.project === project).map(r => {
        const current = r.versions[r.versions.length - 1];
        const flow = (data.requirementFlows || []).find(f => f.requirement === r.id && f.revision === current.revision);
        return Object.assign({}, current, {id:r.id, project:r.project, versions:r.versions, flowState:flow ? flow.state : -1});
    });
}

// 仅调整版本看板的展示顺序。保留未归入交付任务的节点及原有阶段顺序。
function progressRows(records) {
    const ordered = records.filter(r => r.jobOrder !== undefined)
        .sort((a, b) => a.jobOrder - b.jobOrder || a.phase - b.phase);
    let cursor = 0;
    let previous = "";
    return records.map(record => {
        const row = record.jobOrder === undefined ? record : ordered[cursor++];
        if (row.jobOrder !== undefined && row.jobTitle) {
            row.groupTitle = previous === row.workflow ? "" : row.jobTitle;
        }
        previous = row.workflow;
        return row;
    });
}
