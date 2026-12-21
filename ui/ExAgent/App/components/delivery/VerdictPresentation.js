.pragma library
// 只处理已知回执字段。额外字段、异常结构保留原文，不能在阅读视图静默丢失。
function sections(v, tr) {
    const rows = []
    const own = key => Object.prototype.hasOwnProperty.call(v, key)
    const plain = text => text.replace(/[\r\n\u2028\u2029]+/g, " ").replace(/([\\`*_{}\[\]()<>#!|])/g,"\\$1")
    if (own("evidence")) {
        if (v.decision !== 1 || !Array.isArray(v.evidence) || !v.evidence.length || v.evidence.length > 12) return null
        rows.push("## " + tr("验收证据"))
        const keys = ["path","check","observed","sha256"]
        for (const e of v.evidence) {
            if (!e || Object.keys(e).length !== keys.length || !keys.every(k => typeof e[k] === "string")) return null
            rows.push("### " + plain(e.path), tr("核对项") + " · " + plain(e.check),
                      tr("实际结果") + " · " + plain(e.observed), "SHA-256 · " + plain(e.sha256))
        }
    }
    if (own("replan")) {
        const r = v.replan
        if (v.decision !== 2 || !r || !["cause","action","verify"].every(k => typeof r[k] === "string")
            || Object.keys(r).some(k => !["cause","action","verify","target"].includes(k))
            || ("target" in r && typeof r.target !== "string")) return null
        rows.push("## " + tr("返工原因"), plain(r.cause), "## " + tr("修正方案"), plain(r.action),
                  "## " + tr("复核要求"), plain(r.verify))
        if (r.target) rows.push(tr("关联任务") + " · " + plain(r.target))
    }
    return rows
}

function need(code, tr) {
    return tr(["", "文件复核", "浏览器验证", "额外执行权限"][code])
}
