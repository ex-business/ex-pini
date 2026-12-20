pragma ComponentBehavior: Bound
import QtQuick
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
    property bool expanded: false
    readonly property bool canResize: width >= 1000
    readonly property bool documentOnly: reading && (expanded || !canResize)
    onReadingChanged: if (!reading) expanded = false
    data: [
        Item {
            id: body
            width: Math.max(0, area.width - (area.reading && !area.documentOnly ? area.dockWidth + grip.width / 2 : 0))
            height: area.height
            enabled: !area.documentOnly
            opacity: area.documentOnly ? 0 : 1
            clip: area.reading
        },
        Item {
            id: dock
            visible: area.reading
            x: area.documentOnly ? 0 : area.width - width
            width: area.documentOnly ? area.width : area.dockWidth
            height: area.height
            clip: true
        },
        MouseArea {
            id: grip
            visible: area.reading && !area.documentOnly
            x: dock.x - 6
            width: 12
            height: area.height
            hoverEnabled: true
            cursorShape: Qt.SplitHCursor
            // 隐藏项由 Qt 自动跳过，收起时不可在焦点转移前撤销 Tab 属性。
            activeFocusOnTab: true
            onVisibleChanged: if (!visible && focus) focus = false
            Accessible.role: Accessible.Slider
            Accessible.name: Design.UiText.get("调整阅读区宽度")
            Accessible.onIncreaseAction: area.resizeReader(area.dockWidth + 16)
            Accessible.onDecreaseAction: area.resizeReader(area.dockWidth - 16)
            property real offset: 0
            // 在固定父坐标系计算位移，避免分隔条随鼠标移动时反向抖动。
            onPressed: mouse => {
                offset = mouse.x - width / 2
                forceActiveFocus(Qt.MouseFocusReason)
            }
            onPositionChanged: mouse => {
                if (pressed && visible)
                    area.resizeReader(area.width - mapToItem(area, mouse.x, 0).x + offset)
            }
            onDoubleClicked: area.preferredReaderWidth = -1
            Keys.onLeftPressed: area.resizeReader(area.dockWidth + 16)
            Keys.onRightPressed: area.resizeReader(area.dockWidth - 16)
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Home) { area.preferredReaderWidth = -1; event.accepted = true }
            }
            Rectangle {
                x: 5
                width: 1
                height: parent.height
                color: grip.pressed ? Design.Theme.accent : Design.Theme.divider
            }
            Rectangle {
                x: 4
                anchors.verticalCenter: parent.verticalCenter
                width: 3
                height: 32
                radius: 1.5
                color: grip.containsMouse || grip.pressed || grip.activeFocus
                    ? Design.Theme.accent : Qt.alpha(Design.Theme.text, 0.32)
            }
        }
    ]
}
