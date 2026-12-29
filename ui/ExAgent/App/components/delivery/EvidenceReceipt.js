.pragma library

// 只解析明确的员工自报，不从叙述、任务完成或审批反推验证结论。
function read(source) {
    if (!source || source.length > 131072) return null
    const raw = source.trim()
    const line = raw.slice(raw.lastIndexOf("\n")+1)
    const marker = "PINI_EVIDENCE="
    try {
        const tagged = line.startsWith(marker)
        const body = tagged ? JSON.parse(line.slice(marker.length)) :
            JSON.parse(raw.replace(/^```json\r?\n/, "").replace(/\r?\n```$/, ""))
        const data = tagged ? body : body.evidence
        for (const key of ["checked","missing","changes"]) {
            const list = data[key]
            if (!Array.isArray(list) || list.length > 64 || new Set(list).size !== list.length ||
                list.some(s => typeof s !== "string" || !s.trim() || s.length > 240 || /[\u0000-\u001f\u202a-\u202e\u2066-\u2069]/.test(s))) return null
        }
        if (data.missing.some(s => data.checked.includes(s))) return null
        // 同一 missing 数组也承载返工问题。保留原始数字决定，旧式尾注仍按原证据协议解析。
        return {tagged:tagged, decision:!tagged && [1,2,3].includes(body.decision) ? body.decision : undefined,
                checked:data.checked, missing:data.missing, changes:data.changes,
                summary:tagged ? raw.slice(0,raw.length-line.length) :
                    (typeof body.summary === "string" ? body.summary : "")}
    } catch (_) { return null }
}

// 定向补验只提供单员工直达结束的版本，避免把开发链重新派发。
function focused(version) {
    const graph = version.graph
    if (graph?.nodes?.length !== 2 || graph.edges?.length !== 1) return false
    const edge = graph.edges[0]
    return graph.nodes.some(n => n.kind === 1 && n.id === edge.from) &&
           graph.nodes.some(n => n.kind === 6 && n.id === edge.to)
}

// 评审只读投影。仅按两侧唯一的显式编号关联，缺编号或重复编号时原样保留各条，不能按数组位置猜测。
function review(source) {
    if (!source || source.length > 131072 || !/^\s*(?:\{|```json)/.test(source)) return null
    const receipt = read(source)
    // 摘要与扩展证据共用去除围栏后的正文，复制原文仍保留 Markdown。
    const raw = source.trim().replace(/^```json\r?\n/, "").replace(/\r?\n```$/, "")
    let body
    try { body = JSON.parse(raw) }
    catch (_) { return null }
    // 兼容早期仅含结论与摘要的回执，展示明示评分，不推断实测或验收通过。
    if (body?.version === 1 && [1,2].includes(body.decision) &&
        typeof body.summary === "string" && body.summary.trim() &&
        Object.keys(body).every(k => ["version","summary","decision","score"].includes(k)) &&
        (body.score === undefined || Number.isInteger(body.score) && body.score >= 0 && body.score <= 100))
        return {decision:body.decision,summary:body.summary,score:body.score ?? -1,heading:"评审结果",
                revision:"",previous:"",closed:[],pending:[],target:"",fields:[],issues:[],counts:[],checked:[]}
    if (!receipt || receipt.tagged || !receipt.summary.trim()) return null
    const e = body.evidence
    if (![1,2,3].includes(body.decision) || (body.version !== undefined && body.version !== 1) ||
        (body.score !== undefined && (!Number.isInteger(body.score) || body.score<0 || body.score>100)) ||
        (e.target !== undefined && typeof e.target !== "string") ||
        Object.keys(body).some(k => !["version","decision","summary","score","evidence"].includes(k)) ||
        Object.keys(e).some(k => !["target","checked","missing","changes","files","browser","reason","skillChecks","collect","watch"].includes(k))) return null
    if (body.decision === 1 && (e.missing.length || !e.checked.length)) return null
    const parse = text => {
        const match = /^(P[0-2]-\d+)\s*[｜|:：]\s*(.+)$/.exec(text)
        return match ? {id:match[1], text:match[2]} : {id:"",text}
    }
    const missing = e.missing.map(parse), changes = e.changes.map(parse)
    const issues = [], counts = [0,0,0], used = new Set(), unmatched=[]
    function add(item, change, onlyChange) {
        const priority = item.id ? Number(item.id[1]) : -1
        if (priority >= 0) counts[priority]++
        const details = []
        if (change) {
            // 仅拆分明确的字段，叙述内出现相同词语时保留完整说明。
            const fields = /^缺陷[：:](.+?)要求[：:](.+?)复验[：:](.+)$/.exec(change)
            if (fields) {
                details.push({label:"缺陷",text:fields[1]},{label:"要求",text:fields[2]},{label:"复验",text:fields[3]})
            } else details.push({label:"整改",text:change})
        }
        issues.push({code:item.id,priority,title:item.text,details,onlyChange})
    }
    for (const item of missing) {
        const matches = changes.filter(c => c.id === item.id)
        const paired = item.id && matches.length === 1 && missing.filter(m => m.id === item.id).length === 1
        if (paired) {
            used.add(matches[0])
            add(item,matches[0].text,false)
        } else unmatched.push(item.id ? item.id+"｜"+item.text : item.text)
    }
    for (const item of changes) if (!used.has(item)) add(item, "", true)
    const matches = receipt.summary.match(/评分\s*[：:]?\s*(?:100|[1-9]?\d)\s*\/\s*100(?!\d)/g) || []
    // 新旧分数同时出现时只认明确的当前版本和原评审，不按数字大小猜测。
    const pair = /([A-Z]\d+(?:\.\d+)*)\s*评分\s*([1-9]?\d|100)\s*\/\s*100[，,]\s*保留\s*([A-Z]\d+(?:\.\d+)*)\s*原评审评分\s*([1-9]?\d|100)\s*\/\s*100(?!\d)/.exec(receipt.summary)
    const score = body.score !== undefined ? body.score : pair ? Number(pair[2]) :
                  matches.length === 1 ? Number(matches[0].match(/\d+/)[0]) : -1
    const heading = /^(?:独立)?(需求复审|设计复审|需求评审|设计评审|技术验收|独立验收)/.exec(receipt.summary)
    const closed = [], pending = []
    for (const text of e.checked) {
        const done = /^(P[012]-\d+)已闭合[。.:：]\s*(.+)$/.exec(text)
        if (body.decision === 1 && done) closed.push({code:done[1],text:done[2]})
        if (/^【(?:待验证|合规性待确认|风险|需求待确认)】/.test(text)) pending.push(text)
    }
    let extra
    try { extra=fields(raw,["version","score","decision","summary","evidence.target","evidence.checked","evidence.missing","evidence.changes"]) }
    catch (_) { return null }
    return {decision:body.decision,summary:receipt.summary,target:e.target || "",score,closed,pending,
            revision:pair ? pair[1] : "",previous:pair ? pair[3]+"  "+pair[4]+" / 100" : "",
            heading:heading ? heading[1] : "评审结果",issues,counts,unmatched,checked:e.checked,
            fields:extra}
}

// 通用消息只按字段层次展示。保留数字字面量、原始顺序和重复键，不解释未识别的状态或链接。
function fields(source, skip) {
    const tokens = source.match(/"(?:[^"\\]|\\.)*"|[{}\[\]:,]|[^{}\[\]:,\s"]+/g) || []
    let pos=0, count=0
    const entries=[]
    function walk(label, key, level) {
        const token=tokens[pos++]
        if (level>24 || ++count>2048) throw Error("内容过长")
        if (token==="{" || token==="[") {
            const array=token==="[", end=array ? "]" : "}"
            const item={label,level,value:"",size:0}
            const at=entries.length
            if (level>=0) entries.push(item)
            while (pos<tokens.length && tokens[pos]!==end) {
                const name=array ? String(item.size+1) : JSON.parse(tokens[pos++])
                if (!array) pos++
                const path=key ? key+"."+name : name
                const before=entries.length
                walk(name,path,level+1)
                if (skip && skip.includes(path)) entries.splice(before)
                else {
                    // 只有真实数组才按序号排版，数字对象键仍作为原字段名显示。
                    if (array && entries[before]) entries[before].ordinal = item.size + 1
                    item.size++
                }
                if (tokens[pos]===",") pos++
            }
            pos++
            if (!item.size && skip && key==="evidence") entries.splice(at)
            else if (!item.size) item.value=array ? "[]" : "{}"
            else item.value=(array ? "共 " : "")+item.size+(array ? " 项" : " 个字段")
        } else {
            const value=token.startsWith('"') ? JSON.parse(token) : token
            entries.push({label,level,value:value || '""',size:0})
        }
    }
    walk("","",-1)
    return entries
}

// 只将宿主支持的操作列表翻译为阅读步骤。计划不表示执行成功，未知结构保留通用字段视图。
function browserPlan(value) {
    if (!Array.isArray(value?.groups)) return actionPlan(value)
    // 分组取证用计划口径呈现预期，不把预期当成通过记录。未知字段仍保留原通用视图。
    if (Object.keys(value).length !== 1 || !value.groups.length || value.groups.length > 6) return null
    const groups = []
    for (const group of value.groups) {
        if (!Array.isArray(group?.codes) || !group.codes.length ||
            !group.codes.every(code => typeof code === "string" && code.trim()) ||
            typeof group.expected !== "string" || !group.expected.trim() || group.expected.length > 300 ||
            Object.keys(group).length !== 3) return null
        const scene = actionGroup(group.actions)
        if (!scene) return null
        scene.codes = group.codes.join("、")
        scene.expected = group.expected
        groups.push(scene)
    }
    return planView(groups, true)
}

function actionPlan(value) {
    if (!Array.isArray(value?.actions) || Object.keys(value).length !== 1) return null
    const scene = actionGroup(value.actions)
    return scene ? planView([scene], false) : null
}

function planView(groups, grouped) {
    const total = groups.reduce((n, g) => n + g.steps.length, 0)
    const shots = groups.reduce((n, g) => n + g.shots, 0)
    // 摘录仍保留首组预期。阅读面板按组展示一次，截图点仅表示计划中的 snap 指令。
    return {decision:0,heading:"浏览器操作计划",fields:[],score:-1,closed:[],pending:[],
            issues:[],counts:[],checked:[],target:"",previous:"",revision:"",
            plan:{groups,total,shots,grouped},
            summary:grouped ? "计划分 " + groups.length + " 组，共 " + total + " 步。首组预期 " + groups[0].expected :
                             "共 " + total + " 步"}
}

// 只精简可明确识别的单一定位器。保留原值及未知表达式，不根据按钮名称推断操作结果。
function selectorTitle(raw) {
    const match = /^\[data-([a-z0-9-]+)=(["'])([^"'\[\]]+)\2\]$/.exec(raw)
    if (!match) return raw
    const keys = {"map-node":"地图节点", "demand-id":"需求", "warehouse-id":"仓库",
                  "vehicle-id":"车辆", "action":"操作", "tab":"标签页", "robot":"机器人",
                  "order":"订单", "shift":"班次", "index":"索引"}
    return Object.prototype.hasOwnProperty.call(keys, match[1]) ? keys[match[1]] + "  " + match[3] : raw
}

function actionGroup(actions) {
    if (!Array.isArray(actions) || !actions.length || actions.length > 63) return null
    const names = {key:"按键",holdKey:"长按",size:"调整视口",click:"点击",csv:"下载并核对 CSV",doubleClick:"双击",move:"移动指针",
                   insertText:"输入文本",wheel:"定向滚轮",drag:"拖动",reload:"刷新页面",wait:"等待",waitFor:"等待元素",waitReady:"等待就绪",snap:"截图",play:"自动对局"}
    const steps = []
    let shots = 0
    for (const step of actions) {
        if (!Array.isArray(step) || typeof step[0] !== "string" ||
            !Object.prototype.hasOwnProperty.call(names, step[0]) ||
            !step.every(x => typeof x === "string" || typeof x === "number")) return null
        const [op, x, y] = step
        // 只判断能否无损展示参数，计划是否可执行由宿主按本批权限和预算判断。
        const args = step.length - 1
        const pair = ["insertText","wheel","drag","size","waitFor","waitReady","holdKey"].includes(op)
        if (op === "play" ? args !== 1 && args !== 2 : args !== (op === "reload" ? 0 : pair ? 2 : 1)) return null
        const locator = ["csv","click","doubleClick","move","insertText","wheel","drag","waitFor","waitReady"].includes(op)
        if (args && (["size","play","wait"].includes(op) ? !Number.isSafeInteger(x) :
                    typeof x !== "string" || !x.trim())) return null
        if (args === 2 && (["insertText","drag","play"].includes(op) ? typeof y !== "string" || !(op === "insertText" ? y : y.trim()) :
                           !Number.isSafeInteger(y))) return null
        const join = op === "size" ? " × " : op === "drag" ? " → " : " · "
        const unit = ["wait","holdKey","waitFor","waitReady"].includes(op) ? " ms" : ""
        const raw = step.slice(1).join(join) + unit
        const title = locator ? selectorTitle(x) + (args === 2 ? join + (op === "drag" ? selectorTitle(y) : y) : "") + unit : raw
        steps.push({number:steps.length + 1, op, action:names[op], raw, title})
        if (op === "snap") ++shots
    }
    return {steps,shots,codes:"",expected:""}
}

// 其余节点文档沿用已有的任务和工作流专用排版。
function documentView(source) {
    return presentation(source, true)
}

function presentation(source, documentMode) {
    if (!source || source.length>131072 || !/^\s*(?:[\[{]|```json)/.test(source)) return null
    const raw=source.trim().replace(/^```json\r?\n/,"").replace(/\r?\n```$/,"")
    try {
        const value=JSON.parse(raw)
        if (!value || typeof value!=="object") return null
        const verdict=browserPlan(value) || review(raw)
        if (verdict) return verdict
        // 节点中的拆分方案和旧式评审由原专用阅读器解释，其他对象和列表与消息流共用字段排版。
        if (documentMode && value.version === 1 && ("tasks" in value || "decision" in value)) return null
        const rows=fields(raw)
        if (!rows.length) rows.push({label:"内容",value:Array.isArray(value) ? "空列表" : "空对象",level:0,size:0})
        return {decision:0,heading:Array.isArray(value) ? "数据列表" : "消息详情",fields:rows,score:-1,
                closed:[],pending:[],issues:[],counts:[],checked:[],target:"",summary:"",previous:"",revision:""}
    } catch (_) { return null }
}
