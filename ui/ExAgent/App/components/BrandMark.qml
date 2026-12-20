pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

Item {
    id: root
    property bool navigationMark: false
    property var agent: null
    property var delivery: null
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

    // 短暂经过不弹出。浮层位于图标下方，不抢焦点，也不改变导航布局。
    HoverHandler { id: hover; enabled: root.navigationMark; blocking: false }
    readonly property bool showing: visible && navigationMark && hover.hovered && !!Window.window?.active
    onShowingChanged: {
        if (showing) dwell.restart()
        else {
            dwell.stop()
            preview.active = false
        }
    }
    Timer { id: dwell; interval: 10000; onTriggered: preview.active = root.showing }
    Loader {
        id: preview
        parent: root.Overlay.overlay
        active: false
        z: 1
        x: parent ? Math.round(Math.max(6, Math.min(parent.width - width - 6, root.mapToItem(parent, 0, 0).x))) : 0
        y: parent ? Math.round(root.mapToItem(parent, 0, root.height).y + 6) : 0
        sourceComponent: Design.PiniMascot {
            agent: root.agent
            delivery: root.delivery
        }
    }
}
