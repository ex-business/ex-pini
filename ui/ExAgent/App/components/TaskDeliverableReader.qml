pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

// 消息定位到当时的执行，不跟随员工最近打开的版本。预览使用独立只读工作区。
Design.WorkbenchDialog {
    id: dialog
    required property var controller
    required property var entry
    property var preview: null
    property string fileError: ""
    modal: true
    centered: true
    parent: Overlay.overlay
    sizeClass: Design.WorkbenchDialog.Tool
    title: [entry.employee, entry.title || entry.label, Design.UiText.get("任务成果")].filter(Boolean).join(" · ")
    // 切到历史版本后，原消息的授权仍有效也不能替代所选轮次的授权。
    function versionAccessible() {
        if (reader.taskId === entry.task) return true
        return controller.teamRuntime.employeeDocumentVersions(entry.member, entry.task)
            .some(version => version.id === reader.taskId)
    }
    function showFile(item) {
        const verified = controller.teamRuntime.verifiedTaskFile(entry.message, reader.taskId,
                                                                reader.document.digest, item.file, item.sha256)
        fileError = verified.file ? "" : Design.UiText.get("文件已变化或不可读取，请重新打开成果。")
        preview = verified.file ? verified : null
    }
    function back() {
        if (preview) {
            preview = null
            reader.refresh()
        } else close()
    }
    contentItem: ColumnLayout {
        spacing: 8
        Label {
            Layout.fillWidth: true
            visible: !!text
            text: dialog.fileError || (!dialog.preview && reader.document.digest && !reader.document.outputs?.items?.length
                  ? Design.UiText.get("此节点尚无交付文件") : "")
            wrapMode: Text.Wrap
            color: Design.Theme.warning
        }
        Design.EmployeeDocumentReader {
            id: reader
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: !dialog.preview
            controller: dialog.controller
            memberId: dialog.entry.member || ""
            sourceTaskId: dialog.entry.task || ""
            showExecution: false
            fileHandler: item => dialog.showFile(item)
            onDocumentKeyChanged: dialog.fileError = ""
        }
        Loader {
            Layout.fillWidth: true
            Layout.fillHeight: true
            active: !!dialog.preview
            visible: active
            sourceComponent: ColumnLayout {
                id: fileView
                readonly property var target: dialog.preview || ({})
                property bool loaded: false
                // 工作区可能恢复旧页签，目标打开失败时不能把前一份内容当成当前文件。
                readonly property bool exact: loaded && !workspaceView.error
                    && workspaceView.rootPath === target.directory && workspaceView.activePath === target.file
                WorkspaceController { id: workspaceView }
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
                    controller: dialog.controller
                    onCurrentPluginChanged: if (currentPlugin && workspaceView.viewer.id === "markdown") currentPlugin.viewMode = 2
                }
            }
        }
        Design.DialogAction {
            Layout.alignment: Qt.AlignRight
            text: Design.UiText.get(dialog.preview ? "返回文档" : "返回会话")
            onClicked: dialog.back()
        }
    }
}
