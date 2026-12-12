pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 报告与清单按需载入。切换会话或撤权时销毁预览，不在下一轮保留文件与选区。
Design.WorkbenchDialog {
    id: dialog
    required property var controller
    required property var request
    property string openedId: ""
    property int openedRevision: -1
    property bool listing: false
    property var items: []
    property var preview: null
    property string failure: ""
    readonly property bool current: !controller.previewMode && !!openedId && request.kind === 2 && request.id === openedId
        && controller.currentSessionId === request.session
    modal: true
    centered: true
    parent: Overlay.overlay
    sizeClass: Design.WorkbenchDialog.Tool
    title: Design.UiText.get(listing ? "交付文件索引" : "整体验收报告")

    function show(files) {
        if (controller.previewMode) return
        const verified = controller.teamRuntime.participationContext(controller.currentSessionId)
        if (!verified.id || verified.kind !== 2 || verified.id !== request.id) return
        openedRevision = verified.directoryRevision
        listing = files
        openedId = verified.id
        items = files ? controller.teamRuntime.acceptanceFiles(openedId) : []
        if (current) open()
    }
    function showFile(item) {
        const target = controller.teamRuntime.verifiedAcceptanceFile(openedId, item)
        failure = target.file ? "" : Design.UiText.get("文件已变化或不可读取，请重新打开成果。")
        preview = target.file ? target : null
    }
    onCurrentChanged: if (!current && visible) close()
    onClosed: { openedId = ""; items = []; preview = null; failure = "" }
    Timer {
        interval: 2000
        repeat: true
        running: dialog.visible && dialog.current
        onTriggered: {
            const runtime = dialog.controller.teamRuntime
            // 权限目录变动先关闭阅读器。点击文件仍需重新校验每个冻结来源。
            if (!runtime.taskMessageAccessCurrent(dialog.openedRevision)) dialog.close()
        }
    }
    contentItem: ColumnLayout {
        spacing: 8
        Label {
            Layout.fillWidth: true
            visible: !!text
            text: dialog.failure || (dialog.listing && !dialog.items.length ? Design.UiText.get("此节点尚无交付文件") : "")
            color: Design.Theme.secondary
            wrapMode: Text.Wrap
        }
        Loader {
            Layout.fillWidth: true
            Layout.fillHeight: true
            active: dialog.current && dialog.visible
            sourceComponent: dialog.preview ? fileView : dialog.listing ? filesView : reportView
        }
        Design.DialogAction {
            Layout.alignment: Qt.AlignRight
            text: Design.UiText.get(dialog.preview ? "返回文件索引" : "返回会话")
            onClicked: {
                if (dialog.preview) dialog.preview = null
                else dialog.close()
            }
        }
    }
    Component {
        id: fileView
        Design.TaskFilePreview { controller: dialog.controller; target: dialog.preview || ({}) }
    }
    Component {
        id: reportView
        ScrollView {
            id: report
            clip: true
            contentWidth: availableWidth
            Design.ProjectTaskResult {
                width: report.availableWidth
                controller: dialog.controller
                identity: dialog.openedId
                source: dialog.request.report || ""
            }
        }
    }
    Component {
        id: filesView
        ListView {
            id: files
            clip: true
            model: dialog.items
            ScrollBar.vertical: ScrollBar {}
            delegate: Design.ConversationRelatedItem {
                required property var modelData
                width: files.width
                text: modelData.file
                caption: [modelData.title, Design.UiText.get(({validation: "测试验证", development: "开发实现"})[modelData.stage] || "节点成果"),
                          Design.UiText.format("第 %1 轮", [dialog.request.round])].join(" · ")
                onClicked: dialog.showFile(modelData)
            }
        }
    }
}
