.pragma library

// 触发器与流程节点共用字段名，枚举却不同。只转换展示值，确认仍使用原始方案。
const fields = ["kind", "state", "resultOutlet", "connection", "routeMode", "flowVersion",
                "schedule", "condition", "aggregationMs", "capacity", "name"]
const choices = {
    resultOutlet: ["", "仅本地保留", "来源查询全文", "来源查询前 280 字符"],
    kind: ["", "人工发起", "消息触发", "定时触发", "系统事件", "条件触发", "员工委派"],
    state: ["草稿，尚未启用", "已启用", "已暂停"],
    routeMode: ["", "每个目标新建会话", "按同一对象续接"]
}
function summary(rows) {
    // 清空旧规则也属于变更，只有新旧两端均无规则时才在摘要中隐藏。
    return rows.filter(row => !((row.field === "schedule" || row.field === "condition")
        && row.after === "{}" && (row.before === "—" || row.before === "{}")))
        .sort((a,b) => fields.indexOf(a.field) - fields.indexOf(b.field))
}
function display(field, value, translate) {
    if (value === "—") return value
    if (field === "flowVersion") return value === "0" ? translate("只读分析") : "v" + value
    if (field === "schedule" || field === "condition") {
        if (value === "{}") return translate("未配置")
        try {
            const rule = JSON.parse(value)
            if (field === "condition")
                return translate("触发阈值") + " " + rule.threshold + " · " + translate("恢复阈值") + " " + rule.recoveryThreshold
                    + "\n" + translate("观察窗口（秒）") + " " + rule.windowSeconds + " · " + translate("冷却时间（秒）") + " " + rule.cooldownSeconds
            if (rule.expression && rule.timeZone && Object.keys(rule).length === 3)
                return (rule.kind === 1 ? "cron" : "RRULE") + " · " + rule.expression + " · " + rule.timeZone
        } catch (error) { return value }
    }
    const label = choices[field]?.[value]
    return label ? translate(label) : value
}
