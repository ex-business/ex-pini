// 分隔条由多个独立窗口创建，内联类型仅依赖显式属性，不能绑定到当前文件的创建上下文。
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

// 阅读与对话各保留一个实例。窄窗覆盖时冻结对话宽度，避免回收列表、丢失选区和草稿。
Item {
    id: area
    default property alias conversation: body.data
    property alias reader: dock.data
    property int readerWidth: 424
    // 窗口缩小时临时限制栏宽，重新拉宽后恢复用户偏好。
    property int preferredReaderWidth: -1
    readonly property int maximumReaderWidth: Math.max(360, width - 486)
    readonly property int dockWidth: Math.min(maximumReaderWidth,
        Math.max(360, preferredReaderWidth < 0 ? readerWidth : preferredReaderWidth))
    function resizeReader(value) {
        preferredReaderWidth = Math.round(Math.max(360, Math.min(maximumReaderWidth, value)))
    }
    property bool reading: false
    property string readerKey: ""
    property bool expanded: false
    readonly property bool canResize: width >= 1000
    readonly property bool documentOnly: reading && (expanded || !canResize)
    onReadingChanged: if (!reading) expanded = false
    clip: readingMotion.enter.running
    data: [
        Item {
            id: body
            width: Math.max(0, area.width - (area.reading && !area.documentOnly ? area.dockWidth + readingGrip.width / 2 : 0))
            height: area.height
            enabled: !area.documentOnly
            // 右栏进出时保持会话亮度稳定，正文按最终宽度一次排版。
            opacity: area.documentOnly ? 0 : 1
            clip: area.reading
        },
        Item {
            id: dock
            // 阅读区首次打开从右侧淡入。仅合成位移和透明度，不逐帧改变正文宽度。
            transform: Design.EntranceMotion {
                id: readingMotion
                targetItem: dock
                horizontal: true
                reader: true
                contentKey: area.readerKey
            }
            opacity: readingMotion.contentOpacity
            visible: area.reading
            x: area.documentOnly ? 0 : area.width - width
            width: area.documentOnly ? area.width : area.dockWidth
            height: area.height
            clip: true
        },
        Grip {
            id: readingGrip
            host: area
            panelWidth: area.dockWidth
            visible: area.reading && !area.documentOnly
            onResized: value => area.resizeReader(value)
            onResetRequested: area.preferredReaderWidth = -1
        }
    ]

    // 原生 SplitView 保留拖动与布局存储，停靠分栏共用同一视觉反馈。
    component Divider: Item {
        id: line
        implicitWidth: 12
        implicitHeight: 12
        property bool horizontal: height >= width
        property bool highlighted: SplitHandle.hovered || SplitHandle.pressed
        property bool dragging: SplitHandle.pressed
        Rectangle {
            anchors.centerIn: parent
            width: line.horizontal ? 1 : parent.width
            height: line.horizontal ? parent.height : 1
            color: line.dragging ? Design.Theme.accent : Design.Theme.divider
        }
        Rectangle {
            anchors.centerIn: parent
            width: line.horizontal ? 3 : Math.min(32, parent.width)
            height: line.horizontal ? Math.min(32, parent.height) : 3
            radius: 1.5
            color: line.highlighted ? Design.Theme.accent : Qt.alpha(Design.Theme.text, 0.32)
        }
    }
    // 文件目录、联动预览和 PDF 共用同一断点与拖动反馈。
    component PaneSplit: SplitView {
        orientation: width >= 760 ? Qt.Horizontal : Qt.Vertical
        handle: Divider {}
    }
    component Grip: MouseArea {
        id: grip
        required property Item host
        required property real panelWidth
        signal resized(real value)
        signal resetRequested()
        x: host.width - panelWidth - width / 2
        width: 12
        height: host.height
        hoverEnabled: true
        preventStealing: true
        cursorShape: Qt.SplitHCursor
        // 隐藏项由 Qt 自动跳过，收起时不可在焦点转移前撤销 Tab 属性。
        activeFocusOnTab: true
        onVisibleChanged: if (!visible && focus) focus = false
        Accessible.role: Accessible.Slider
        Accessible.name: Design.UiText.get("调整阅读区宽度")
        Accessible.onIncreaseAction: grip.resized(panelWidth + 16)
        Accessible.onDecreaseAction: grip.resized(panelWidth - 16)
        property real offset: 0
        // 在固定父坐标系计算位移，避免分隔条随鼠标移动时反向抖动。
        onPressed: mouse => {
            offset = mouse.x - width / 2
            forceActiveFocus(Qt.MouseFocusReason)
        }
        onPositionChanged: mouse => {
            if (pressed && visible)
                grip.resized(host.width - mapToItem(host, mouse.x, 0).x + offset)
        }
        onDoubleClicked: grip.resetRequested()
        Keys.onLeftPressed: grip.resized(panelWidth + 16)
        Keys.onRightPressed: grip.resized(panelWidth - 16)
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Home) { grip.resetRequested(); event.accepted = true }
        }
        Divider {
            anchors.fill: parent
            highlighted: grip.containsMouse || grip.pressed || grip.activeFocus
            dragging: grip.pressed
        }
    }
}
