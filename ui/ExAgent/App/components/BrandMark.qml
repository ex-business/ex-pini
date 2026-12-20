pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 品牌资源集中加载，只有导航图标参与动效，不改变布局与点击范围。
Item {
    id: root
    property bool navigationMark: false
    implicitWidth: 48
    implicitHeight: 48
    Accessible.name: "Pini Agent"
    readonly property bool animated: navigationMark && visible && !!Window.window?.active
                                     && Design.Theme.motionEnabled && Design.InteractionMotion.allowed
    onAnimatedChanged: if (!animated) {
        blink.stop()
        nod.stop()
        face.rotation = 0
        face.eyeHeight = 4
    }
    HoverHandler {
        enabled: root.animated
        onHoveredChanged: if (hovered && root.animated && !nod.running) nod.start()
    }
    Image {
        id: face
        anchors.fill: parent
        property real eyeHeight: 4
        sourceSize: root.navigationMark ? Qt.size(Math.round(width * 2), Math.round(height * 2)) : Qt.size(-1, -1)
        source: root.navigationMark ? "../assets/figma/logo.svg" : "../assets/pini.png"
        fillMode: Image.PreserveAspectFit
        mipmap: true
        // 眼睛沿用导航 SVG 的 28×28 坐标，静止时完整展示原始矢量图。
        Item {
            visible: root.navigationMark && face.eyeHeight < 4 && face.status === Image.Ready
            width: 28; height: 28
            anchors.centerIn: parent
            scale: Math.min(face.width, face.height) / 28
            Rectangle {
                x: 4.5; y: 11; width: 11; height: 6; radius: 2
                color: "#142953"
                Rectangle { x: 1.5; anchors.verticalCenter: parent.verticalCenter; width: 2; height: face.eyeHeight; radius: 1; color: "white" }
                Rectangle { x: 7.5; anchors.verticalCenter: parent.verticalCenter; width: 2; height: face.eyeHeight; radius: 1; color: "white" }
            }
        }
    }
    Timer {
        interval: 7200
        repeat: true
        running: root.animated
        onTriggered: if (!nod.running) blink.start()
    }
    SequentialAnimation {
        id: blink
        NumberAnimation { target: face; property: "eyeHeight"; to: 0.8; duration: 75; easing.type: Easing.InQuad }
        NumberAnimation { target: face; property: "eyeHeight"; to: 4; duration: 105; easing.type: Easing.OutQuad }
    }
    SequentialAnimation {
        id: nod
        NumberAnimation { target: face; property: "rotation"; to: -7; duration: 130; easing.type: Easing.OutQuad }
        NumberAnimation { target: face; property: "rotation"; to: 0; duration: 210; easing.type: Easing.InOutQuad }
    }
}
