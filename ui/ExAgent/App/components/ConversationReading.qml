pragma ComponentBehavior: Bound
import QtQuick

// 只在当前窗口保留最近的阅读锚点。保存消息 ID 和相对偏移，不缓存正文、控件或权限。
QtObject {
    property string session: ""
    readonly property var marks: new Map()
    function remember(view, top) {
        if (!session || view.jumpMessageId || view.loadingOlder) return
        if (view.followingEnd || view.atYEnd) {
            marks.delete(session)
            return
        }
        if (!top || top.index < 0) return
        marks.delete(session)
        marks.set(session, { session: session, message: top.messageId,
            position: view.controller.messages.totalCount - view.count + top.index,
            offset: view.contentY - top.y })
        if (marks.size > 32) marks.delete(marks.keys().next().value)
    }
    function resume(view) {
        session = view.controller.previewMode ? "" : view.controller.currentSessionId
        const mark = marks.get(session)
        if (!mark || !view.visible) return false
        view.seekMessage(mark)
        return true
    }
}
