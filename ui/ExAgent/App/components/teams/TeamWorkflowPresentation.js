.pragma library
function state(value) {
    return ["待确认", "执行中", "等待审查决定", "全部完成", "存在失败、取消或审查返工", "已取消", "待核对", "已暂停", "正在停止"][value] || "未知状态";
}
function taskState(value) {
    return ["待确认", "排队中", "正在派发", "正在执行", "已完成", "失败", "已取消", "待核对", "被阻止"][value] || "未知状态";
}
