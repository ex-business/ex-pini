pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design
import "WorkflowGraph.js" as Graph

// 桌面仅投影当前可见批次，双击时才重新向 Runtime 核实权限。
QtObject {
    id: pet
    required property var host
    readonly property rect bounds: enabled && host.visible && host.visibility !== Window.Minimized
        ? Qt.rect(host.x,host.y,host.width,host.height) : Qt.rect(0,0,0,0)
    onBoundsChanged: sync()
    enum Job { General, Product, Artist, Developer, Tester, Reviewer }
    // 只根据宿主提供的职位选择动作，不分析员工姓名或消息正文。
    function job(role) {
        if (/审核|评审|reviewer/i.test(role)) return PiniMascot.Reviewer
        if (/测试|验收|tester|\bqa\b/i.test(role)) return PiniMascot.Tester
        if (/设计|designer/i.test(role)) return PiniMascot.Artist
        if (/开发|前端|后端|developer/i.test(role)) return PiniMascot.Developer
        if (/产品|需求分析|product/i.test(role)) return PiniMascot.Product
        return PiniMascot.General
    }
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
            const row = byId.get(t.member) || {member:t.member,name:names.get(t.member),count:0,pose:next,job:job(summary.role(t)),tasks:[]}
            if (priority[next] > priority[row.pose]) row.pose = next
            row.tasks.push([t.id,t.hasRun,t.startedAt])
            row.count++
            byId.set(t.member,row)
        }
        return Array.from(byId.values(), row => {
            row.scope = JSON.stringify([summary.identity,batch.id,row.member,row.tasks])
            return row
        })
    }
    readonly property bool motion: Design.Theme.motionEnabled
    // 同一帧内的批次和员工变化合并投递，避免新批次读到旧表情。
    function projectAvatar() {
        if (enabled) Design.AvatarPlugin.update(pose, members, motion, batch.id || "",bounds)
    }
    function sync() { Qt.callLater(projectAvatar) }
    onBatchChanged: sync()
    onPoseChanged: sync()
    onMotionChanged: sync()
    property Connections bridge: Connections {
        target: Design.AvatarPlugin
        function onLocate(batchId,member,scope) {
            pet.locate(pet.batch.id === batchId && pet.members.some(r=>r.member===member && r.scope===scope) ? scope : "")
        }
        function onChanged() {
            if (pet.picker?.visible) pet.picker.close()
        }
        function onProjectionRequested() { pet.sync() }
    }
    // 选择器只保存宿主侧短期快照。打开和选择时均通过原会话接口重新校验。
    property Dialog picker: Dialog {
        parent: pet.host.contentItem
        anchors.centerIn: parent
        width: Math.min(380,parent.width-24)
        modal: true
        title: Design.UiText.get("选择会话")
        standardButtons: Dialog.Close
        property var choices: []
        property string scope
        contentItem: ListView {
            implicitHeight: Math.min(324,Math.max(44,contentHeight))
            clip: true
            model: pet.picker.choices
            Label { visible: !pet.picker.choices.length; text: Design.UiText.get("会话已更新，请重新选择") }
            delegate: Button {
                required property var modelData
                width: ListView.view.width
                // 同名任务仍需能区分，短编号仅在桌面展示。
                flat: true
                height: 42
                text: modelData.title + " · #" + modelData.id.slice(0,8)
                Accessible.name: text
                contentItem: Label {
                    text: parent.text
                    elide: Text.ElideMiddle
                    verticalAlignment: Text.AlignVCenter
                }
                onClicked: pet.locate(pet.picker.scope, modelData.id)
            }
        }
    }
    function locate(scope, task = "") {
        picker.close()
        picker.choices = []
        if (enabled && summary?.observing && summary.projectId === summary.controller.currentProjectId) {
            summary.refresh()
            const row = members.find(r => r.scope === scope)
            if (row) {
                const options = summary.rows.filter(t => t.member === row.member && t.hasRun === 1 && (!task || task === t.id))
                const visible = options.filter(t => {
                    const result = summary.runtime.workflowGraphTaskTarget(batch.id,t.id)
                    return result.session && !result.error && !result.conversationError
                })
                if (visible.length === 1) { summary.inspect(visible[0].id,false); return }
                picker.scope = scope
                picker.choices = visible
            }
        }
        picker.open()
    }
    onMembersChanged: {
        if (picker?.visible) { picker.choices = []; picker.close() }
        sync()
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
