pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

Item {
    id: root
    property bool navigationMark: false
    property Design.PiniMascot mascot
    implicitWidth: 48
    implicitHeight: 48
    Accessible.name: "Pini Agent"
    Image {
        anchors.fill: parent
        sourceSize: root.navigationMark ? Qt.size(Math.round(width * 2), Math.round(height * 2)) : Qt.size(-1, -1)
        source: root.navigationMark ? "../assets/figma/logo.svg" : "../assets/pini.png"
        fillMode: Image.PreserveAspectFit
        mipmap: true
    }

    // 轻点仍交给收起栏的展开按钮，只有拖过系统阈值才把助手带出。
    HoverHandler {
        id: hover
        enabled: root.navigationMark && !!root.mascot?.enabled
        blocking: false
        cursorShape: Qt.OpenHandCursor
    }
    DragHandler {
        id: pull
        enabled: hover.enabled
        target: null
        acceptedButtons: Qt.LeftButton
        cursorShape: Qt.ClosedHandCursor
        onActiveChanged: {
            if (active) root.mascot.pull(root.mapToGlobal(centroid.position))
            else if (root.mascot) root.mascot.release()
        }
        onActiveTranslationChanged: if (active) root.mascot.pull(root.mapToGlobal(centroid.position))
    }
    readonly property bool hovering: visible && hover.hovered && !pull.active && !!Window.window?.active
    onHoveringChanged: {
        if (hovering) dwell.restart()
        else {
            dwell.stop()
            if (mascot) mascot.leaveLogo()
        }
    }
    Timer {
        id: dwell
        interval: 10000
        onTriggered: if (root.hovering && root.mascot) root.mascot.preview(root.mapToGlobal(0, root.height + 4))
    }
}
