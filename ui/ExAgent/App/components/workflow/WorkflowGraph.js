.pragma library

// 图编辑契约使用数字类型；发布快照不能随草稿编辑改变。
var Employee = 1, Condition = 2, Parallel = 3, Loop = 4, Approval = 5, End = 6
function initial() {
    return {version:1,nodes:[{id:"analysis",name:"需求分析",kind:1,x:280,y:40,employee:"",limit:3},{id:"review",name:"需求评审",kind:5,x:280,y:180,employee:"",limit:3},{id:"end",name:"交付",kind:6,x:280,y:320,employee:"",limit:3}],edges:[{from:"analysis",to:"review",label:""},{from:"review",to:"end",label:""}]}
}
function copy(value) { return JSON.parse(JSON.stringify(value)) }
function validate(graph, translate) {
    var t=translate || function(value){return value}
    var errors=[], ids=new Set(), nodes=graph.nodes || [], edges=graph.edges || []
    if(!nodes.length)errors.push(t("流程至少需要一个节点"))
    nodes.forEach(function(n){
        if(!n.id || ids.has(n.id))errors.push(t("节点标识重复或为空"))
        ids.add(n.id)
        if(!n.name.trim())errors.push(t("节点名称不能为空"))
        if(n.kind===Employee && !n.employee)errors.push(n.name+t("：未分配数字员工"))
        if(n.kind===Loop && (!Number.isInteger(n.limit)||n.limit<1||n.limit>100))errors.push(n.name+t("：循环上限须为1至100"))
        var exits=edges.filter(function(e){return e.from===n.id})
        if(n.kind!==End && !exits.length)errors.push(n.name+t("：缺少输出连接"))
        if(n.kind===Condition && !exits.some(function(e){return e.label==="default"}))errors.push(n.name+t("：缺少默认分支"))
        if(n.kind===Parallel && exits.length<2)errors.push(n.name+t("：并行至少需要两路"))
    })
    edges.forEach(function(e){if(!ids.has(e.from)||!ids.has(e.to)||e.from===e.to)errors.push(t("连接目标无效"))})
    var starts=nodes.filter(function(n){return !edges.some(function(e){return e.to===n.id})})
    if(starts.length!==1)errors.push(t("流程必须有且只有一个入口"))
    if(!nodes.some(function(n){return n.kind===End}))errors.push(t("流程缺少结束节点"))
    function reachable(id, seen) {
        if(seen.has(id))return
        seen.add(id)
        edges.filter(function(e){return e.from===id}).forEach(function(e){reachable(e.to,seen)})
    }
    if(starts.length===1){var reached=new Set();reachable(starts[0].id,reached);if(nodes.some(function(n){return !reached.has(n.id)}))errors.push(t("存在入口不可达的节点"))}
    nodes.filter(function(n){return n.kind===Parallel}).forEach(function(n){
        var branches=edges.filter(function(e){return e.from===n.id}).map(function(e){var found=new Set();reachable(e.to,found);return found})
        if(branches.length>1 && !nodes.some(function(target){return target.id!==n.id&&branches.every(function(branch){return branch.has(target.id)})}))errors.push(n.name+t("：并行分支缺少共同汇合节点"))
    })
    // 循环必须经过显式循环节点，禁止普通节点形成隐式死循环。
    var visiting=new Set(),visited=new Set()
    function visit(id){
        if(visiting.has(id)){errors.push(t("存在未声明的循环连接"));return}
        if(visited.has(id))return
        var n=nodes.find(function(n){return n.id===id})
        if(!n || n.kind===Loop)return
        visiting.add(id)
        edges.filter(function(e){return e.from===id}).forEach(function(e){visit(e.to)})
        visiting.delete(id);visited.add(id)
    }
    nodes.forEach(function(n){visit(n.id)})
    return Array.from(new Set(errors))
}

// 仅当前修订允许返回需求主会话。归属由运行时核对冻结图和启动键。
function deliveryTargets(runs) {
    return new Map(runs.filter(r => !r.sourceRun && r.requirementId && r.requirementVersion === r.latestRevision)
        .map(r => [r.id,r.requirementId]))
}

// 短标识只用于展示，任务、文档和权限仍按完整批次 ID 读取。
function batchLabel(id, revision, format) {
    if (!id) return ""
    const shortId = id.slice(0,8)
    return revision ? format("需求 v%1 · 批次 #%2",[revision,shortId]) : format("批次 #%1",[shortId])
}

function headline(goal) {
    return String(goal || "").trim().split(/[\r\n]/,1)[0].slice(0,160)
}

// 历史裁定仅从宿主读取，运行完成和普通放行均不能替代验收。
var Accepted = 1, Deferred = 2
function waitLabel(reason) {
    return ["等待","等待补证","等待环境恢复","等待补充信息"][reason] || "等待"
}
function runLabel(run) {
    if (run.deliveryOutcome === Deferred) return "暂缓交付"
    if (run.state === 1 && run.deliveryGate && !run.deliveryOutcome) {
        return run.deliveryDecision === 1 ? "验证通过 · 待人工验收" :
            run.deliveryDecision === 2 ? "需要返工" : "验证证据不足"
    }
    if (run.state === 1) {
        if (run.approvalPending === 1) return "待审批"
        if (run.toolApprovalPending === 1) return "等待工具审批"
        if (run.waitReason) return waitLabel(run.waitReason)
        if (run.queuePending === 1) return "排队中"
    }
    if (run.state === 4) {
        if (run.deliveryOutcome === Accepted) return "已验收"
        // 流程完成与人工验收分开显示，不从节点结束推断验收通过。
        return "流程已完成"
    }
    return ({1:"执行中",2:"已暂停",5:"失败",6:"已取消",7:"待核对"})[run.state] || ""
}
// 批次和总览共用同一投影，失败、人工等待优先于一般运行状态。
function progressColor(step, theme) {
    if (!step) return theme.secondary
    if (step.failed) return theme.danger
    if (step.attention) return theme.warning
    if (step.running) return theme.accent
    return theme.secondary
}
function outcomeColor(run, theme) {
    if (run.deliveryOutcome === Deferred) return theme.warning
    return theme.secondary
}
function runDetail(run,translate) {
    // 保留原验收状态及版本，存储位置只作为次要说明。
    const details = run.archiveState === 1 ? [translate("已归档")] : []
    if (run.deliveryGate && run.deliveryVersion)
        details.push(translate("原交付") + " " + run.deliveryVersion.slice(0,8))
    else if (run.state === 4 && run.deliveryOutcome)
        details.push(translate("运行已结束"),run.deliveryDecision === 3 ? translate("验证证据不足") :
            run.deliveryDecision === 2 ? translate("需要返工") : "")
    return details.filter(Boolean).join(" · ")
}
// 先保留需要处理的运行，再按冻结版本展示已验收批次。其他历史保持原有时间顺序。
function runPriority(run) {
    if ([1,2,7].includes(run.state)) return 0
    return run.deliveryOutcome === Accepted ? 1 : 2
}
function compareRuns(a,b) {
    return runPriority(a)-runPriority(b) || (runPriority(a) === 1 ? b.version-a.version : 0)
        || String(b.updatedAt).localeCompare(String(a.updatedAt))
}

// 与 TeamTaskState 一致。拿到调度令牌并不意味着员工已经开始执行。
var TaskQueued = 1, TaskStarting = 2, TaskRunning = 3
// 项目概览与运行详情使用相同的令牌、人工等待和中断状态。
// 运行视图按已冻结的选择展示责任人，设计图和旧批次保留原负责人。
function assignedMember(record, node) {
    const pool = record.staffing?.[node.id]
    return pool?.members?.[pool.choice] || node.employee
}

function progressRecords(record, employees, translate) {
        return (record.graph?.nodes || []).map(n => {
            const tokens = (record.tokens || []).filter(t => t.node === n.id && t.state !== 3);
            const events = (record.history || []).filter(e => e.node === n.id);
            const waiting = tokens.some(t => t.state === 2), joining = tokens.some(t => t.state === 4);
            const hasTask = state => tokens.some(t => t.state === 1 && t.taskState === state);
            // 工具授权等待仍持有工作区，但不计入实际执行时限。
            const missing = tokens.find(t => t.wait)?.wait;
            const approval = tokens.some(t => t.approvalPending === 1);
            const executing = tokens.some(t => t.state === 1 && t.taskState === TaskRunning && t.approvalPending !== 1);
            const starting = hasTask(TaskStarting);
            const queued = tokens.find(t => t.taskState === TaskQueued);
            const reason = queued?.queueReason;
            const blocker = queued?.blockedByNode && record.graph.nodes.find(x => x.id === queued.blockedByNode);
            const live = tokens.find(t => t.taskState === TaskRunning);
            const duration = ms => ms >= 1000 ? " · " + Math.floor(ms/1000) + "秒" : "";
            const queue = ["排队中","等待前置任务","员工会话占用","实例并发已满","等待会话就绪","准备独立目录","工作区占用","等待执行名额","模型服务退避中"][reason] || "排队中";
            const nextStep = ["等待调度","前置完成后自动继续","会话空闲后自动继续","名额释放后自动继续","核对会话配置","等待目录准备完成","目录释放后自动继续","等待租约释放","退避结束后自动续接"][reason] || "等待调度";
            const running = executing || starting;
            // 审批和实际执行分别计时，排队只展示同一批次内的占用节点。
            const activity = executing ? live?.engineWait || (live?.collecting === 1 ? "自动补证" : "执行中") + duration(live?.executionMs) :
                starting ? "启动中" : approval ? "等待工具审批" + duration(live?.approvalWaitMs) :
                queued ? queue + (blocker ? " · " + blocker.name : "") + duration(queued.queueMs) : "";
            const task = tokens.find(t => !!t.task)?.task || [...events].reverse().find(e => !!e.task)?.task || "";

            return {
                id: n.id,
                title: n.name,
                employee: n.kind === 5 ? translate("由你审批") : n.kind === 1 ? employees.find(e => e.id === assignedMember(record, n))?.name || translate("数字员工") : translate("流程控制"),
                task: task,
                state: tokens.length ? 1 : events.some(e => e.state === 4) ? 4 : 0,
                queueHint: queued && record.state === 1 ? [n.name, queue, blocker?.name, nextStep].filter(Boolean).join(" · ") : "",
                running: running,
                attention: waiting || approval || !!missing,
                failed: record.state === 5 && record.deliveryOutcome !== Deferred && !!tokens.length,
                status: record.deliveryGate === n.id && record.deliveryOutcome ? runLabel(record) :
                    record.state === 5 && tokens.length ? "失败" : record.state === 7 && tokens.length ? "待核对" : record.state === 6 && tokens.length ? (running ? "正在停止" : "已取消") :
                    waiting ? "待审批" : missing ? waitLabel(missing) : activity || (joining ? "等待汇合" : tokens.length ? "等待" :
                    events.length ? "已完成" : record.state === 4 ? "未经过" : "等待")
            };
        });
    }

// 只读总览只整理单列节点之间的留白，分支保留设计器坐标，绝不修改执行快照。
function overviewColumn(nodes) {
    if (!nodes.length || !nodes.every(n => n.x === nodes[0].x)) return null
    const order = nodes.map(n => n.y).sort((a,b) => a-b)
    if (new Set(order).size !== nodes.length) return null
    const indices = new Map(order.map((y,i) => [y,i]))
    return nodes.map(n => Object.assign({}, n, {x: 0, y: indices.get(n.y) * 144}))
}

// 将同侧互相覆盖的连线分轨。只在布局改变时计算，滚动重绘复用轨道。
function overviewRails(edges, byId) {
    const tracks = []
    let margin = 48
    for (const reverse of [true, false]) {
        const spans = []
        edges.forEach((edge, index) => {
            const a = byId.get(edge.from), b = byId.get(edge.to)
            if (!a || !b || (reverse ? b.y >= a.y : b.y - a.y <= 144)) return
            spans.push({index, top:Math.min(a.y,b.y), bottom:Math.max(a.y,b.y)})
        })
        spans.sort((a,b) => a.top-b.top)
        const ends = []
        for (const span of spans) {
            let lane = ends.findIndex(end => end < span.top)
            if (lane < 0) lane = ends.length
            ends[lane] = span.bottom
            tracks[span.index] = 32 + lane * 24
            margin = Math.max(margin, tracks[span.index] + 24)
        }
    }
    return {tracks,margin}
}

// 并行任务只展示最长单项与批次墙钟时间。外部干预无法从宿主事件完整推断。
function retrospective(record) {
    const r = record.retrospective
    const seconds = ms => ms < 0 ? "未知" : Math.ceil(ms / 1000) + "秒"
    const name = id => (record.graph.nodes || []).find(n => n.id === id)?.name || "未知节点"
    const lines = ["批次复盘 · " + seconds(r.elapsedMs) + " · " + r.tasks + " 项任务 · 返工 " + r.reworks +
        " 次 · 缺证报告 " + r.missingReports + " 份 · 故障 " + r.failures + " 次 · 重试 " + r.retries + " 次"]
    if (r.longestNode) lines.push("最长任务（含等待） " + name(r.longestNode) + " " + seconds(r.longestMs) +
        (r.queueNode ? " · 最长末次排队 " + name(r.queueNode) + " " + seconds(r.maxQueueMs) : ""))
    lines.push("终验通过 " + r.acceptedReviews + " 次 · 人工审批 " + r.humanDecisions + " 次 " + seconds(r.humanWaitMs) +
        " · 工具审批累计 " + seconds(r.toolWaitMs) + (r.missingTiming ? "（另有 " + r.missingTiming + " 次计时缺失）" : "") + " · 外部接管待核对")
    return lines.join("\n")
}

// 只用已有的候选数量定位，不在选择器中提前读取或展示尚未复核权限的任务。
var reportWindow = 5
function reportRanges(count, label) {
    const labels = []
    for (let i = 0; i < count; i += reportWindow) {
        const end = Math.min(count, i + reportWindow)
        labels.push(label + "  " + (i + 1) + (end > i + 1 ? "–" + end : "") + " / " + count)
    }
    return labels
}
