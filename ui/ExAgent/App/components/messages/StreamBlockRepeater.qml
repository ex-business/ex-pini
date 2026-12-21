pragma ComponentBehavior: Bound
import QtQuick

// 仅保存位置，正文和权限仍由调用方实时绑定。整表替换会让已排版的段落重新异步加载。
Repeater {
    id: root
    required property int slotCount
    model: ListModel { id: positions }
    property bool initialized: false
    function reconcile() {
        const target = Math.max(0, slotCount)
        if (target < positions.count) {
            positions.remove(target, positions.count - target)
        } else if (target > positions.count) {
            const added = []
            for (let i = positions.count; i < target; ++i) added.push({ordinal: i})
            positions.append(added)
        }
    }
    onSlotCountChanged: if (initialized) reconcile()
    Component.onCompleted: {
        initialized = true
        reconcile()
    }
}
