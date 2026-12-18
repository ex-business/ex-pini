pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

// 任务消息和整体验收共用同一只读预览，只渲染校验过的精确目标。
ColumnLayout {
    id: fileView
    required property var target
    required property var controller
    property bool loaded: false
    // 工作区可能恢复旧页签，目标打开失败时不能把前一份内容当成当前文件。
    readonly property bool exact: loaded && !workspaceView.error
        && workspaceView.rootPath === target.directory && workspaceView.activePath === target.file
    WorkspaceController {
        id: workspaceView
        // 预览插件和文件的独立窗口使用同一份已核验来源。
        readonly property var threadSource: fileView.target
    }
    Component.onCompleted: {
        workspaceView.bindReadOnlyFolder(target.directory)
        if (workspaceView.rootPath === target.directory)
            workspaceView.previewWorkspaceFile(target.file)
        loaded = true
    }
    Label {
        Layout.fillWidth: true
        text: fileView.target.file || ""
        textFormat: Text.PlainText
        elide: Text.ElideMiddle
        color: Design.Theme.secondary
    }
    Label {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: !fileView.exact
        text: workspaceView.error ? Design.UiText.error(workspaceView.error)
            : Design.UiText.get("文件已变化或不可读取，请重新打开成果。")
        wrapMode: Text.Wrap
        color: Design.Theme.warning
    }
    Design.FilePreview {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: fileView.exact
        workspace: workspaceView
        controller: fileView.controller
        onCurrentPluginChanged: if (currentPlugin && workspaceView.viewer.id === "markdown") currentPlugin.viewMode = 2
    }
}
