pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.Chat
import ExAgent.App as Design
Item {
    id: root
    required property WorkspaceController workspace
    required property QtObject controller
    signal openWindow(string component, var properties, url resource, string title)
    // 图片工具和画布分帧创建；切到其他查看器时 Loader 随旧插件一起销毁。
    Loader {
        anchors.fill: parent
        asynchronous: true
        sourceComponent: Design.WorkspaceImageViewer {
            imageInfo: root.workspace.imageInfo
            controller: root.controller
            onDetachRequested: root.openWindow("WorkspaceImageViewer.qml",
                {imageInfo:root.workspace.imageInfo,allowDetach:false},
                root.workspace.imageInfo.url,root.workspace.imageInfo.name)
        }
    }
}
