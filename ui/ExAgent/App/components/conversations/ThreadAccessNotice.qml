pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 权限观察独立于消息列表，撤权隐藏正文后仍能检测恢复。普通会话不启动轮询。
Item {
    id: guard
    required property var controller
    required property bool active
    readonly property var runtime: controller.teamRuntime
    readonly property string session: active && !controller.previewMode ? controller.currentSessionId : ""
    property int generation: 0
    readonly property var access: {
        if (!session || !runtime) return {}
        const change = generation
        return runtime.employeeThreadAccess(session, "")
    }
    readonly property bool blocked: access.readable === false
    visible: blocked
    Connections {
        target: guard.runtime
        function onChanged() {
            if (guard.session) ++guard.generation
        }
    }
    Timer {
        running: guard.access.readable !== undefined
        interval: 2000
        repeat: true
        onTriggered: {
            if (guard.blocked || !guard.runtime.taskMessageAccessCurrent(guard.access.revision))
                ++guard.generation
        }
    }
    Design.InterfaceLabel {
        anchors.centerIn: parent
        width: Math.max(0, parent.width - 48)
        horizontalAlignment: Text.AlignHCenter
        text: Design.UiText.get("请核对员工的项目授权。")
        color: Design.Theme.secondary
        font.pixelSize: Design.Theme.bodySize
        wrapMode: Text.Wrap
    }
}
