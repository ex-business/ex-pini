pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// 页面保留控制器和菜单，只把当前可见的操作行交给窗口。独立窗口没有插槽时原地显示。
Item {
    id: root
    default property alias elements: line.data
    property alias spacing: line.spacing
    property bool promote: true
    property bool settings: false
    property bool notifications: false
    readonly property var bar: ApplicationWindow.window?.header
    readonly property bool inBar: promote && !!bar?.headingHost
    readonly property real lineWidth: line.width
    implicitHeight: inBar ? 0 : line.implicitHeight
    implicitWidth: inBar ? 0 : line.implicitWidth
    readonly property RowLayout lineItem: RowLayout {
        id: line
        parent: root.inBar ? root.bar.headingHost : root
        anchors.fill: parent
        spacing: 6
        // 覆盖页出现时，后台会话仍挂载，但不能占用标题或响应点击。
        visible: root.visible && (!root.inBar || (root.settings === root.bar.settingsOpen &&
                 (root.settings || root.notifications === root.bar.notificationsOpen)))
        enabled: root.enabled
    }
}
