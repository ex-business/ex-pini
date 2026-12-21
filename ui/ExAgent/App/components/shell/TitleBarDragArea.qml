pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls

// 标题栏留白统一处理双击与系统拖动，按钮和页签不经过此区域。
MouseArea {
    id: root
    required property ApplicationWindow windowHandle
    property point pressPosition
    property bool moveStarted: false
    enabled: windowHandle !== null
    acceptedButtons: Qt.LeftButton
    preventStealing: true
    scrollGestureEnabled: false
    onPressed: mouse => {
        pressPosition = Qt.point(mouse.x, mouse.y)
        moveStarted = false
    }
    onPositionChanged: mouse => {
        if (!pressed || moveStarted) return
        // 按下即启动系统拖动会吞掉第二次点击；超过系统拖动距离才移交窗口管理器。
        if (Math.abs(mouse.x - pressPosition.x) + Math.abs(mouse.y - pressPosition.y) < Qt.styleHints.startDragDistance) return
        moveStarted = true
        windowHandle.startSystemMove()
    }
    onDoubleClicked: {
        if (windowHandle.visibility === Window.Maximized) windowHandle.showNormal()
        else if (windowHandle.visibility !== Window.FullScreen) windowHandle.showMaximized()
    }
    onReleased: moveStarted = false
    onCanceled: moveStarted = false
    onWheel: wheel => { wheel.accepted = false }
}
