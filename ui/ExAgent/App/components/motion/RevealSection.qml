pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ExAgent.App as Design

// 长文档保持最终排版宽度，只改变外层裁剪高度。流式更新与窗口缩放不触发展开。
Item {
    id: section
    required property bool expanded
    property bool available: true
    default property alias contents: stack.data
    // 身份变更直接结束旧过渡，不跨批次展示正文。
    property string contentKey: ""
    onContentKeyChanged: if (travel && travel.running) travel.complete()
    readonly property bool displayed: available && (expanded || fraction > 0)
    readonly property bool animate: mounted && available && Design.Theme.motionEnabled && Design.InteractionMotion.allowed
    property bool mounted: false
    property real fraction: expanded && available ? 1 : 0
    Component.onCompleted: mounted = true
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    visible: displayed
    enabled: expanded && available
    implicitHeight: Math.round(stack.implicitHeight * fraction)
    clip: travel.running || fraction < 1
    // 收起期间不允许再操作正文；权限或项目变化立即撤下，不等待动画完成。
    property ColumnLayout content: ColumnLayout {
        id: stack
        parent: section
        width: section.width
        opacity: 0.55 + 0.45 * section.fraction
    }
    Behavior on fraction {
        enabled: section.animate
        NumberAnimation {
            id: travel
            // 长报告小幅延长，保持主题关闭动效及自定义时长的约定。
            duration: Math.min(300, Math.round(Design.Theme.disclosureDuration *
                (section.expanded ? 1.35 : 1.1)))
            easing.type: Easing.InOutQuad
        }
    }
    property Design.MotionRegistration registration: Design.MotionRegistration { running: travel.running }
    onAnimateChanged: if (!animate && travel && travel.running) travel.complete()
}
