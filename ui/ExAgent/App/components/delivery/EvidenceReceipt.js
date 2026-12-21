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
        return {tagged:tagged,checked:data.checked, missing:data.missing, changes:data.changes,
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
