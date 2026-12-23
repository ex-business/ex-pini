pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

Rectangle {
    id: avatar
    required property string employee
    property bool waiting: false
    property bool verified: false
    implicitWidth: 26
    implicitHeight: 26
    radius: width / 2
    readonly property color ink: waiting ? Design.Theme.warning : verified
        ? (Design.Theme.success) : Design.Theme.accent
    color: Qt.tint(Design.Theme.sidebar, Qt.alpha(ink, Design.Theme.dark ? 0.22 : 0.12))
    // 消息、侧栏和依赖图共享同一头像。状态由独立描边呈现，不改变人员身份。
    border.width: waiting || verified ? 1 : 0
    border.color: ink
    Design.DefaultAvatar {
        anchors.fill: parent
        anchors.margins: avatar.border.width > 0 ? 2 : 0
        identity: avatar.employee
    }
}
