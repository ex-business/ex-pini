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
                if (next.height <= 0) continue
                const y = Math.round(next.y - rule.padding)
                let start = y
                if (rule.header !== undefined && rule.header >= 0 && rule.header < rule.next) {
                    const rect = surface.positionToRectangle(rule.header)
                    if (rect.height > 0) start = Math.max(0, Math.round(rect.y - rule.padding))
                }
                positions.push({line: y, headerHeight: Math.max(0, y - start)})
                continue
            }
            const bottom = surface.rowBottom(rule.ends || [], rule.padding)
            if (bottom > 0) positions.push({line: bottom, headerHeight: 0})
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
        id: divider
        required property var modelData
        y: modelData.line
        width: overlay.surface.width
        height: 1
        color: Design.Theme.border
        // 表头色块置于正文之后，不盖住文字和选区。
        z: -1
        Rectangle {
            width: parent.width
            height: divider.modelData.headerHeight
            y: -height
            visible: height > 0
            color: Qt.alpha(Design.Theme.accent, Design.Theme.dark ? 0.095 : 0.052)
        }
    }
}
