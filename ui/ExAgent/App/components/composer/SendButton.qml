pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

// 固定几何的独立控件，避免 Controls 内容尺寸或背景层级吞掉语音波形。
Item {
    id: root
    property bool hasText: false
    property bool running: false
    property bool stopping: false
    property bool textual: false
    signal triggered()
    implicitWidth: textual ? Math.max(64,caption.implicitWidth+24) : 30
    implicitHeight: textual ? 32 : 30
    scale: Design.Theme.motionEnabled && mouse.pressed ? 0.94 : 1
    Behavior on scale { NumberAnimation { duration: Design.Theme.pressDuration; easing.type: Easing.OutCubic } }
    // 发送入口始终显示箭头，空草稿禁用；不展示尚未接入的语音能力。
    enabled: running ? !stopping : hasText
    opacity: enabled ? 1 : 0.45
    activeFocusOnTab: enabled
    Accessible.role: Accessible.Button
    Accessible.name: Design.UiText.get(running ? (stopping ? "正在停止" : "停止执行") : "发送消息")
    Accessible.onPressAction: if (enabled) triggered()
    Rectangle { anchors.fill: parent; radius: root.textual ? Design.Theme.controlRadius : width / 2; color: Design.Theme.accent }
    Text {id:caption;anchors.centerIn:parent;visible:root.textual;text:Design.UiText.get(root.running?(root.stopping?"正在停止":"停止执行"):"发送");font.pixelSize:Design.Theme.bodySize;color:Design.Theme.accentForeground}
    Design.Icon { x: 6; y: 6; width: 18; height: 18; name: "arrow"; visible: !root.running && !root.textual; color: Design.Theme.accentForeground }
    Design.Icon {
        anchors.centerIn: parent
        visible: root.running && !root.textual
        width: 16; height: 16
        name: "stop"
        color: Design.Theme.accentForeground
    }
    MouseArea { id: mouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.triggered() }
    Keys.onSpacePressed: triggered()
    Keys.onReturnPressed: triggered()
    ToolTip.visible: mouse.containsMouse
    ToolTip.text: root.running ? root.Accessible.name : Design.UiText.get("发送 · Enter")
}
