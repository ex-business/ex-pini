pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 只记来路与目标标识。返回时重新读取授权，不缓存消息或跨项目复用身份。
QtObject {
    id: origin
    required property QtObject controller
    readonly property string session: controller.currentSessionId
    property var source: null
    readonly property bool available: !!source && source.target === controller.currentSessionId
    // 宿主切换会话时先清掉旧来源。仅在本次同步导航内衔接侧栏，不用它决定返回或读取权限。
    property var movingThread: null
    readonly property var thread: movingThread || (available ? source : null)
    function duringTransfer(from, action) {
        if (!from?.threadTask || !from.requirement) return action()
        const previous = movingThread
        movingThread = from
        try { return action() }
        finally { movingThread = previous }
    }
    readonly property string label: !available ? Design.UiText.get("返回项目工作台")
        : source.member ? Design.UiText.format("返回 %1", [source.name])
        : Design.UiText.get("返回需求与计划")
    onSessionChanged: if (source && source.target !== session) clear()
    function clear() { source = null }
    // 桌面副本的属性通知可能晚于宿主切换回执，已核对的目标不能被旧绑定覆盖。
    function remember(from, target = controller.currentSessionId) {
        if (target && from) source = Object.assign({}, from, {target})
    }
}
