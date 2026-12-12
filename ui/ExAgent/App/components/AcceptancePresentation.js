.pragma library

const participation = { waiting: 0, handled: 3, failed: 5 }
const flow = { complete: 4 }
const verdict = { passed: 1, rework: 2 }
const acceptanceKind = 2

function canComment(request) {
    return request.kind === acceptanceKind && [participation.waiting, participation.failed].includes(request.state)
        && request.flowState !== flow.complete
}

// 沿用人工参与协议的数字状态，已处理的旧轮次不能被后续的验收结果覆盖。
function status(request, tr) {
    if (request.state === participation.handled && request.flowState === flow.complete
        && request.round === request.roundCount) return tr("验收已完成")
    return tr(["等待你的意见", "意见已收到", "AI 正在处理", "已处理", "原版本已失效", "处理未完成"][request.state] || "当前会话")
}

function delivery(item, tr) {
    if (item.validation === verdict.passed) return tr("测试通过")
    if (item.validation === verdict.rework) return tr("需返工")
    return tr("本轮交付")
}
