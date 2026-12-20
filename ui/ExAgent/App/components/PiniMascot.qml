pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design
import "WorkflowGraph.js" as Graph

// 桌面仅投影当前可见批次，不创建动画窗口，不另行查询 Runtime。
QtObject {
    id: pet
    required property var agent
    required property var delivery
    enum Pose { Idle, Work, Run, Done, Waiting, Alert, Queued }
    enum BatchState { ActiveBatch = 1, CompletedBatch = 4 }
    enum TaskState { Confirm = 0, Finished = 4, Failed = 5, Cancelled = 6, Check = 7, Blocked = 8 }
    readonly property bool enabled: Design.AvatarPlugin.state === Design.AvatarPlugin.Running
    readonly property var summary: enabled ? delivery : null
    readonly property var batch: summary?.batch || ({})
    readonly property int pose: {
        if (!enabled) return PiniMascot.Idle
        if (agent?.approval?.token || agent?.stopping) return PiniMascot.Waiting
        if (agent?.busy) return PiniMascot.Work
        if (!batch.id) return PiniMascot.Idle
        if (batch.deliveryOutcome === Graph.Deferred) return PiniMascot.Waiting
        if (batch.state === PiniMascot.CompletedBatch) return PiniMascot.Done
        if (batch.state === PiniMascot.Failed) return PiniMascot.Alert
        if (summary.gates.length || summary.attention || batch.state !== PiniMascot.ActiveBatch)
            return PiniMascot.Waiting
        return PiniMascot.Run
    }
    function taskPose(t) {
        if (t.treeState === 3 || t.signal > 1 || [PiniMascot.Failed,PiniMascot.Blocked].includes(t.state))
            return PiniMascot.Alert
        if (t.signal === 1 || (summary.gates.length && batch.deliveryTask === t.id)) return PiniMascot.Waiting
        if (t.state === PiniMascot.Finished) return PiniMascot.Done
        if (t.state === PiniMascot.Cancelled) return PiniMascot.Idle
        if (batch.state !== PiniMascot.ActiveBatch) return PiniMascot.Waiting
        if (t.state === Graph.TaskRunning) return PiniMascot.Work
        if (t.state === Graph.TaskStarting) return PiniMascot.Run
        return t.state === Graph.TaskQueued ? PiniMascot.Queued : PiniMascot.Waiting
    }
    readonly property var members: {
        if (!batch.id) return []
        const byId = new Map(), names = new Map()
        for (const e of batch.employees || []) names.set(e.member, e.name)
        // 同人多任务优先显示异常和待确认。只把显示名、数量及动作交给插件。
        const priority = [1,4,3,0,5,6,2]
        for (const t of summary.rows) {
            if (!t.member || !names.has(t.member)) continue
            const next = taskPose(t)
            const row = byId.get(t.member) || {name:names.get(t.member),count:0,pose:next}
            if (priority[next] > priority[row.pose]) row.pose = next
            row.count++
            byId.set(t.member,row)
        }
        return Array.from(byId.values())
    }
    readonly property bool motion: Design.Theme.motionEnabled
    function sync() { if (enabled) Design.AvatarPlugin.update(pose, members, motion) }
    onMembersChanged: sync()
    onPoseChanged: sync()
    onMotionChanged: sync()
    property Connections bridge: Connections {
        target: Design.AvatarPlugin
        function onProjectionRequested() { pet.sync() }
    }
    function pull(point) { Design.AvatarPlugin.present(Design.AvatarPlugin.Dragging,point) }
    function release() {
        if (Design.AvatarPlugin.mode === Design.AvatarPlugin.Dragging)
            Design.AvatarPlugin.present(Design.AvatarPlugin.Pinned)
    }
    function preview(point) {
        if (Design.AvatarPlugin.mode === Design.AvatarPlugin.Hidden)
            Design.AvatarPlugin.present(Design.AvatarPlugin.Preview,point)
    }
    function leaveLogo() {
        if (Design.AvatarPlugin.mode === Design.AvatarPlugin.Preview)
            Design.AvatarPlugin.present(Design.AvatarPlugin.Hidden)
    }
    function putAway() { Design.AvatarPlugin.stop() }
}
