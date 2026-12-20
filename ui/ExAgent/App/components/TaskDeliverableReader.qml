pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 文档、索引和文件预览共用同一阅读面板。文件返回后保留版本、目录、批注与滚动位置。
Pane {
    id: root
    required property var controller
    required property var entry
    required property bool inputReady
    required property bool expanded
    required property bool canResize
    readonly property var runtime: controller.teamRuntime
    readonly property bool listing: !!entry.listing
    property string deliveryBatch: ""
    property bool flowComplete: false
    property var preview: null
    property string fileError: ""
    // 切换交付任务时先清除原文件预览，避免旧附件覆盖新正文。
    onEntryChanged: { preview = null; fileError = "" }
    signal closeRequested()
    signal resizeRequested()
    signal referenceRequested(string reference)
    padding: preview ? 12 : 24
    background: Rectangle {
        color: Design.Theme.sidebar
        Rectangle { width: 1; height: parent.height; color: Design.Theme.border }
    }
    function accessCurrent() {
        // 文件预览会隐藏正文，但不能停止检查原版本。索引从当前验收请求复核全部来源。
        return listing || reader.accessCurrent()
    }
    function validate(task, digest, quoting) {
        // 需求主会话不继承员工的转发权限，禁止跨任职直接引用。
        if (deliveryBatch) return !quoting && visible && !controller.previewMode && reader.accessCurrent()
            && runtime.employeeTaskDetails(entry.member,task,"").document?.digest === digest
        if (!visible || controller.previewMode || controller.currentSessionId !== entry.session
                || !runtime.taskMessageAccessCurrent(entry.directoryRevision)) return false
        if (reader.legacyReport) return !quoting && !!reader.legacySource()
        if (!entry.request) {
            const source = runtime.taskMessageIndex()[entry.message]
            if (!source || source.task !== entry.task || source.run !== entry.run || source.digest !== entry.digest
                    || source.member !== entry.member || source.session !== entry.session) return false
        }
        // 打开历史后仍须分别核对消息和所选版本。引用只写入当前会话草稿，不切换或提交审批。
        const version = reader.availableVersions().find(v => v.id === task)
        if (!version || (version.digest && version.digest !== digest)) return false
        const fresh = runtime.employeeTaskDetails(entry.member, task, "")
        return fresh.document?.digest === digest && (!quoting || (fresh.document.canQuote === true
            && runtime.canQuoteDocument(entry.task, task)))
    }
    function showFile(item) {
        const target = deliveryBatch ? runtime.verifiedDeliveryFile(deliveryBatch, entry.task, reader.taskId,
                                                               reader.document.digest, item.file, item.sha256)
            : listing ? runtime.verifiedAcceptanceFile(entry.request, item)
            : runtime.verifiedTaskFile(entry.message, reader.taskId, reader.document.digest, item.file, item.sha256)
        fileError = target.file ? "" : Design.UiText.get("文件已变化或不可读取，请重新打开成果。")
        // 文件查看器在创建时绑定目录。同一面板内换文件必须释放旧的只读实例。
        preview = null
        preview = target.file ? Object.assign({}, target, {
            selectedPath: item.file,
            threadArtifact: listing ? item.task : reader.taskId,
            threadSession: deliveryBatch ? "" : entry.session || ""
        }) : null
    }
    contentItem: ColumnLayout {
        spacing: 8
        Design.InterfaceLabel {
            Layout.fillWidth: true
            visible: !!text
            text: root.fileError
            color: Design.Theme.warning
            wrapMode: Text.Wrap
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true; Layout.minimumWidth: 0
            visible: !!text && !root.preview && reader.taskId === root.entry.task
            text: [root.entry.sourceLabel, root.flowComplete ? Design.UiText.get("流程已完成") : ""].filter(Boolean).join(" · ")
            font.pixelSize: 12; color: Design.Theme.secondary; wrapMode: Text.Wrap
        }
        Design.DeliveryFilePicker {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            files: root.listing || root.entry.request || !reader.document.digest ? [] : reader.document.outputs?.items || []
            selected: root.preview?.selectedPath || ""
            visible: files.length > 0
            onRequested: item => {
                if (!item) { root.preview = null; root.fileError = ""; return }
                if (reader.permitted()) root.showFile(item)
                else { root.preview = null; root.fileError = Design.UiText.get("文件已变化或不可读取，请重新打开成果。") }
            }
        }
        Design.EmployeeDocumentReader {
            id: reader
            Layout.fillWidth: true; Layout.fillHeight: true
            visible: !root.listing && !root.preview
            controller: root.controller
            memberId: root.entry.member || ""
            threadSession: root.deliveryBatch ? "" : root.entry.session || ""
            sourceTaskId: root.entry.task || ""
            sourceDigest: root.entry.digest || ""
            acceptanceId: root.entry.request || ""
            readerTitle: root.entry.request ? Design.UiText.get("整体验收报告")
                         : [root.entry.employee, Design.UiText.get("任务成果")].filter(Boolean).join(" · ")
            closable: true
            canResize: root.canResize
            expanded: root.expanded
            showExecution: false
            showFiles: false
            showQuoteAction: !root.deliveryBatch
            canQuote: !root.deliveryBatch && root.inputReady && root.controller.projects.writable && root.controller.currentSessionId === root.entry.session
                && !!document.digest && root.runtime.canQuoteDocument(root.entry.task, taskId)
            validateAction: (task, digest) => root.validate(task, digest, false)
            fileHandler: item => root.showFile(item)
            onDocumentKeyChanged: root.fileError = ""
            onCloseRequested: root.closeRequested()
            onResizeRequested: root.resizeRequested()
            onQuoteRequested: (reference, task, digest) => {
                if (root.validate(task, digest, true)) root.referenceRequested(reference)
            }
        }
        Loader {
            Layout.fillWidth: true; Layout.fillHeight: true
            active: root.listing
            visible: active && !root.preview
            sourceComponent: Design.AcceptanceFileIndex {
                controller: root.controller
                entry: root.entry
                onFileRequested: item => root.showFile(item)
                onCloseRequested: root.closeRequested()
            }
        }
        Loader {
            Layout.fillWidth: true; Layout.fillHeight: true
            active: !!root.preview
            visible: active
            sourceComponent: Design.TaskFilePreview {
                controller: root.controller
                target: root.preview || ({})
            }
        }
        Design.DialogAction {
            visible: !!root.preview
            Layout.alignment: Qt.AlignRight
            text: Design.UiText.get(root.listing ? "返回文件索引" : "返回文档")
            onClicked: root.preview = null
        }
    }
}
