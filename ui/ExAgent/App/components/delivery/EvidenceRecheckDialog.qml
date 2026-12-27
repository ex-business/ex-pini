pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 只在原报告上提交新增证据。独立补证流程有自己的版本选择、审批及用量。
Design.WorkbenchDialog {
    id: dialog
    required property var runtime
    required property string projectId
    required property string batchId
    required property string waitingTask
    readonly property string identity: [projectId,batchId,waitingTask].join("/")
    property var report: ({})
    property var review: ({})
    property string failure: ""
    readonly property bool confirming: !!review.stamp
    readonly property bool supported: typeof runtime?.previewEvidenceRecheck === "function" &&
                                      typeof runtime?.submitEvidenceRecheck === "function"
    parent: Overlay.overlay
    centered: true
    modal: true
    title: confirming ? "确认同版复验" : "提交新增证据"
    preferredHeight: 456
    onIdentityChanged: if (visible) close()
    onClosed: { report = ({}); review = ({}); file.clear(); failure = "" }
    // 先展示窗口，再按当前权限读取报告，避免长会话的同步读取阻塞首次绘制。
    onOpened: Qt.callLater(loadReport)
    function read() {
        if (!supported || !runtime.writable || !projectId || !batchId || !waitingTask) return null
        const key = identity
        let details
        try { details = runtime.workflowGraphTaskDetails(batchId,waitingTask) }
        catch (error) { return null }
        const check = details?.verification
        if (key !== identity || !opened || !details?.document?.digest || !check?.version || !check.evidenceFolder) return null
        return {identity:identity, digest:details.document.digest, member:details.task?.member || "",
                version:check.version, folder:check.evidenceFolder, missing:check.missing || []}
    }
    function begin() {
        if (visible) return
        report = ({})
        review = ({})
        failure = ""
        file.clear()
        open()
    }
    function loadReport() {
        if (!opened) return
        const current = read()
        if (!opened) return
        report = current || ({})
        failure = current ? "" : "报告不可用，请检查项目、版本和读取权限。"
    }
    // 工作区撤权、报告被替换或原任务已续接时，撤下原文和确认入口。
    function currentReport() {
        if (!opened || !report.identity) return false
        const current = read()
        if (current && JSON.stringify(current) === JSON.stringify(report)) return true
        report = ({}); review = ({}); file.clear()
        failure = "报告或权限已变化，请刷新后核对。"
        return false
    }
    Timer { running: dialog.opened && !!dialog.report.identity; interval: 2400; repeat: true; onTriggered: dialog.currentReport() }
    Connections {
        target: dialog.runtime
        function onChanged() { if (dialog.opened && dialog.report.identity) Qt.callLater(dialog.currentReport) }
    }
    function proceed() {
        if (!currentReport()) return
        if (confirming) {
            if (runtime.submitEvidenceRecheck(review)) { close(); return }
            review = ({})
            failure = runtime.error || "无法补验当前交付。"
            return
        }
        const name = file.text.trim()
        const request = {project:projectId, run:batchId, task:waitingTask, version:report.version,
                         path:name.includes("/") ? name : report.folder + name}
        const result = runtime.previewEvidenceRecheck(request)
        failure = result?.stamp ? "" : result?.error || "无法核对文件，请检查相对路径。"
        if (!failure) review = Object.assign({},request,result)
    }
    component Note: Design.InterfaceLabel {
        Layout.fillWidth: true; Layout.minimumWidth: 0
        font.pixelSize: Design.Theme.bodySize; color: Design.Theme.secondary
        textFormat: Text.PlainText; wrapMode: Text.Wrap
    }
    contentItem: ScrollView {
        id: body
        contentWidth: availableWidth
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        clip: true
        ColumnLayout {
            width: body.availableWidth
            spacing: 10
            Note {
                visible: !dialog.report.identity && !dialog.failure
                text: Design.UiText.get("正在核对原报告和读取权限…")
            }
            ColumnLayout {
                Layout.fillWidth: true; Layout.minimumWidth: 0
                visible: !!dialog.report.identity
                spacing: 9
                Note {
                    color: Design.Theme.text; font.weight: Font.Medium
                    text: [dialog.report.member, Design.UiText.get("原交付") + " " + (dialog.report.version || "").slice(0,10),
                           Design.UiText.get("待补验") + " " + (dialog.report.missing?.length || 0)].filter(Boolean).join("  ·  ")
                }
                // 长缺项按弹窗实际宽度排版，避免嵌套的文本区以最窄隐式宽度反复测量。
                Flickable {
                    id: gaps
                    visible: !!dialog.report.missing?.length && !dialog.confirming
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    Layout.minimumHeight: 102; Layout.preferredHeight: 102
                    contentWidth: width; contentHeight: missingText.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds
                    flickableDirection: Flickable.VerticalFlick
                    ScrollBar.vertical: ScrollBar {}
                    clip: true
                    onVisibleChanged: if (visible) contentY = 0
                    TextEdit {
                        id: missingText
                        width: Math.max(1,gaps.width - 12)
                        color: Design.Theme.text; font.family: Design.Theme.font
                        readOnly: true; selectByMouse: true; wrapMode: Text.Wrap
                        textFormat: Text.PlainText; font.pixelSize: Design.Theme.bodySize
                        text: (dialog.report.missing || []).join("\n\n")
                        Accessible.name: Design.UiText.get("待补验")
                    }
                }
                Note {
                    visible: !dialog.confirming
                    text: Design.UiText.get("将新文件放到工作区内以下目录，再输入文件名。")
                }
                TextEdit {
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    readOnly: true; selectByMouse: true; textFormat: Text.PlainText
                    wrapMode: TextEdit.Wrap; color: Design.Theme.text
                    font.family: Design.Theme.font; font.pixelSize: Design.Theme.bodySize
                    text: dialog.confirming ? dialog.review.path + "\nSHA-256  " + dialog.review.hash : dialog.report.folder || ""
                    Accessible.name: Design.UiText.get(dialog.confirming ? "证据文件和摘要" : "证据目录")
                }
                Design.DialogInput {
                    id: file
                    visible: !dialog.confirming
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    placeholderText: Design.UiText.get("文件名，例如 mobile-01.png")
                    Accessible.name: placeholderText
                    maximumLength: 200; selectByMouse: true
                    onTextEdited: dialog.failure = ""
                }
                Note {
                    text: Design.UiText.get(dialog.confirming ?
                        "确认后，原验收员工将收到文件路径、摘要和可能的文字摘录，按原版本只读复验。会使用模型额度，不代替签收。" :
                        "文件名使用英文字母、数字、短横线或下划线。支持 png、jpg、pdf、txt、md、json，最大 4 MB。")
                }
            }
            Note {
                visible: !!dialog.failure
                color: Design.Theme.danger
                text: Design.UiText.error(dialog.failure)
            }
        }
    }
    footer: Design.WorkbenchDialogActions {
        primaryText: dialog.confirming ? "确认复验" : "核对文件"
        primaryEnabled: dialog.runtime.writable && !!dialog.report.identity && !!file.text.trim()
        onCancelled: dialog.confirming ? dialog.review = ({}) : dialog.close()
        onPrimaryRequested: dialog.proceed()
    }
}
