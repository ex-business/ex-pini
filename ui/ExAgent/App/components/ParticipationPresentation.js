.pragma library

// 统一展示同一请求的短编号。实际消息仍绑定完整 ID、来源摘要和修订号。
function reference(request) {
    const id = String(request.request || request.id || "").slice(0, 8)
    return id ? "R-" + id : ""
}

function kind(request, tr) {
    return tr(request.kind === 4 ? "补充信息" : request.kind === 5 ? "选择请求" : "人工参与")
}

function version(request, tr) {
    if (request.kind >= 4)
        return tr("来源") + " " + String(request.source || "").slice(0, 8)
    const original = "v" + request.revision
    if (request.state === 4 && request.currentRevision > request.revision)
        return original + " → v" + request.currentRevision
    return original
}

function tag(request, tr) {
    if (request.unavailable) return tr("参与事项暂不可读，请核对访问权限。")
    if (request.expired) return tr("原版本已失效") + " · " + reference(request)
    return [kind(request, tr), reference(request), request.kind < 4 ? "v" + request.revision : "", tr(request.title || "")]
        .filter(Boolean).join(" · ")
}

function status(request, tr) {
    if (request.state === 0 && request.kind === 5) return tr("待选择")
    if (request.state === 0 && request.kind === 4) return tr("待补充")
    return tr(["等待你的意见", "意见已收到", "AI 正在处理", "已处理", "原版本已失效", "处理未完成"][request.state] || "")
}
