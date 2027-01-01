pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

// 会话与上下文只创建一次。收起和窄屏抽屉切换不重建消息列表，保留草稿、选区与滚动位置。
Item {
    id: root
    default property alias content: body.data
    property alias contextContent: panel.data
    property Item backdrop: null
    readonly property int gap: backdrop ? 16 : 6
    property real contextWidth: 264
    // 不同上下文保留各自默认宽度，窄窗抽屉不覆盖用户的分栏偏好。
    property real customWidth: -1
    onContextWidthChanged: customWidth = -1
    readonly property real dockWidth: Math.max(240, Math.min(width - 486,
        customWidth < 0 ? contextWidth : customWidth))
    property real compactThreshold: 1000
    // 专业阅读面板打开时临时隐藏上下文，不覆盖用户的停靠展开偏好。
    property bool contextEnabled: true
    property bool expanded: true
    property bool narrowOpen: false
    readonly property bool compact: width < compactThreshold
    readonly property bool contextVisible: contextEnabled && (compact ? narrowOpen : expanded)
    signal contextClosed()

    function toggle() {
        if (!contextEnabled) return
        if (compact) narrowOpen = !narrowOpen
        else expanded = !expanded
    }
    function closeContext() {
        if (compact) narrowOpen = false
        else expanded = false
    }
    onContextEnabledChanged: if (!contextEnabled) narrowOpen = false
    onCompactChanged: narrowOpen = false
    onVisibleChanged: if (!visible) narrowOpen = false

    data: [
        Item {
            id: body
            width: Math.max(0, root.width - (root.contextEnabled && !root.compact && root.expanded ? root.dockWidth + root.gap : 0))
            height: root.height
        },
        FocusScope {
            id: panel
            transform: Design.EntranceMotion { targetItem: panel; horizontal: true }
            // 只重挂载同一个面板，不销毁内容；停靠布局不依赖弹层的 position 动画。
            parent: root.compact ? popup.contentItem : root
            x: root.compact ? 0 : root.width - width
            width: root.compact ? popup.availableWidth : root.dockWidth
            height: root.compact ? popup.availableHeight : root.height
            // 关闭时内容随弹层一起淡出，不能先隐藏文字后只留下空底色。
            visible: root.visible && root.contextEnabled && (root.compact ? popup.visible : root.expanded)
            Rectangle {
                anchors.fill: parent
                color: root.backdrop && !root.compact ? "transparent" : Design.Theme.sidebar
                Loader {
                    anchors.fill: parent
                    active: !!root.backdrop && !root.compact && panel.visible
                    sourceComponent: Design.GlassPanel {sky: root.backdrop; minimumCoverage: .73}
                }
                Rectangle { visible: root.compact; width: 1; height: parent.height; color: Design.Theme.divider }
            }
        },
        Design.ConversationReadingArea.Grip {
            host: root
            panelWidth: root.dockWidth
            visible: root.contextVisible && !root.compact
            Accessible.name: Design.UiText.get("调整面板大小")
            onResized: value => root.customWidth = Math.max(240, Math.min(root.width - 486, Math.round(value)))
            onResetRequested: root.customWidth = -1
        },
        Popup {
            id: popup
            parent: root
            width: Math.min(root.contextWidth, root.width)
            height: root.height
            x: root.width - width
            y: 0
            padding: 0
            modal: true
            dim: true
            Overlay.modal: Rectangle { color: Qt.alpha(Design.Theme.text, 0.08) }
            focus: true
            visible: root.visible && root.contextEnabled && root.compact && root.narrowOpen
            closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
            onClosed: {
                root.narrowOpen = false
                root.contextClosed()
            }
            enter: Transition { NumberAnimation { property: "opacity"; from: 0.86; to: 1; duration: Design.Theme.motionEnabled && Design.InteractionMotion.allowed ? 140 : 0; easing.type: Easing.OutCubic } }
            exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: Design.Theme.disclosureDuration; easing.type: Easing.OutCubic } }
            background: Rectangle { color: Design.Theme.sidebar }
            contentItem: Item {}
        }
    ]
}
