pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

Repeater {
    id: overlay
    required property Design.SelectableText surface
    required property var rules
    model: []
    // 复用或换宽时，表格索引和 TextEdit 可能处于两次不同的布局。等本轮绑定完成后一次读取坐标。
    function refresh() {
        if (!surface || !rules || !rules.length || !surface.visible || surface.width <= 0) {
            if (count) model = []
            return
        }
        const positions = []
        surface.ensureTextLayout()
        const length = surface.length
        for (const rule of rules) {
            // 下一行首格的顶边由整行高度决定，不能与上一行最右侧的短文本取中点。
            if (rule.next !== undefined) {
                if (rule.next < 0 || rule.next > length) continue
                const next = surface.positionToRectangle(rule.next)
                if (next.height > 0) positions.push(Math.round(next.y - rule.padding))
                continue
            }
            let bottom = 0
            for (const end of rule.ends || []) {
                if (end < 0 || end > length) { bottom = 0; break }
                const rect = surface.positionToRectangle(end)
                if (rect.height <= 0) { bottom = 0; break }
                bottom = Math.max(bottom, rect.y + rect.height)
            }
            if (bottom > 0) positions.push(Math.round(bottom + rule.padding))
        }
        model = positions
    }
    function schedule() {
        if (rules?.length || count) Qt.callLater(overlay.refresh)
    }
    onRulesChanged: schedule()
    property Connections layoutSignals: Connections {
        target: overlay.surface
        function onWidthChanged() { overlay.schedule() }
        function onFontChanged() { overlay.schedule() }
        function onTextChanged() { overlay.schedule() }
        function onImplicitHeightChanged() { overlay.schedule() }
        function onLengthChanged() { overlay.schedule() }
        function onVisibleChanged() { overlay.schedule() }
    }
    delegate: Rectangle {
        required property real modelData
        y: modelData
        width: overlay.surface.width
        height: 1
        color: Design.Theme.border
    }
}
