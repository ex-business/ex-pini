pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id: root
    required property var controller
    property var files: []
    property int selected: 0
    property string taskId: ""
    property var preview: null
    // 任务切换立即撤下旧画面。仅可见时打开已授权文件，避免后台标签预加载。
    onTaskIdChanged: { preview = null; selected = 0; Qt.callLater(openFile) }
    onFilesChanged: {
        if (selected >= files.length) selected = 0
        if (!files.length || preview?.sha256 !== files[selected]?.sha256) preview = null
        Qt.callLater(openFile)
    }
    onVisibleChanged: if (visible) Qt.callLater(openFile)
    Component.onCompleted: Qt.callLater(openFile)
    function selectFile(index) {
        if (index < 0 || index >= files.length) return
        selected = index
        openFile()
    }
    function openFile() {
        if (!visible) return
        const file = files[selected]
        if (!file?.directory || !file.file) { preview = null; return }
        if (preview?.directory === file.directory && preview.file === file.file && preview.sha256 === file.sha256) return
        preview = null
        preview = Object.assign({}, file, {threadArtifact:taskId})
    }
    Label {
        visible: !root.files.length
        text: Design.UiText.get("此节点尚无交付文件")
        color: Design.Theme.secondary
    }
    Design.DeliveryFilePicker {
        Layout.fillWidth: true; Layout.fillHeight: true
        visible: root.files.length > 0
        controller: root.controller
        scope: root.taskId
        files: root.files
        target: root.preview
        onRequested: item => root.selectFile(root.files.findIndex(f => f.file === item.file && f.sha256 === item.sha256))
    }
}
