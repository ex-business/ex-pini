pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id: root
    required property var controller
    property string requirementId: ""
    property int revision: 0
    property bool historical: false
    property var snapshot: ({})
    property bool canQuote: false
    signal noteRequested(var note)
    // 切换版本时旧卡片可能尚未销毁，引用前再按当前版本和摘要读取已保存的批注。
    function quoteNote(note) {
        if (!canQuote || priorKey !== documentKey || note.requirement !== requirementId
                || note.revision !== revision || !note.id) return
        const fresh = controller.teamRuntime.requirementDocumentNotes(requirementId, revision)
        const saved = (fresh.notes || []).find(item => item.id === note.id)
        if (fresh.error || !saved || !fresh.digest || fresh.digest !== note.digest) {
            failure = fresh.error || "需求版本已变化，请重新打开后编辑。"
            snapshot = fresh
            return
        }
        noteRequested(saved)
    }
    property string quote: ""
    property string requestId: ""
    property string failure: ""
    property var drafts: ({})
    property string priorKey: ""
    readonly property string documentKey: requirementId + ":" + revision
    spacing: 12
    function refresh() { snapshot = requirementId && revision > 0 ? controller.teamRuntime.requirementDocumentNotes(requirementId, revision) : ({}) }
    function capture(text) {
        // 重新展开不等于重新引用；空选区保留草稿，超长选区不能沿用旧引用。
        if (historical || !text.length) return
        if (text.length > 1000) {
            quote = ""
            failure = Design.UiText.get("引用内容不能超过 1000 字，请缩小选区后重试。")
            return
        }
        quote = text
        failure = ""
    }
    // 阅读不同修订时分别保留未提交意见，批注不能串到另一份文档。
    onDocumentKeyChanged: Qt.callLater(() => {
        if (priorKey === documentKey) return
        if (priorKey) drafts[priorKey] = {text: comment.text, quote: quote, request: requestId}
        const saved = drafts[documentKey] || ({})
        comment.text = saved.text || ""; quote = saved.quote || ""; requestId = saved.request || ""
        failure = ""; priorKey = documentKey; refresh()
    })
    onVisibleChanged: if (visible) refresh()
    onQuoteChanged: requestId = ""
    Design.InterfaceLabel { text: Design.UiText.get("文档批注"); color: Design.Theme.text; font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium }
    Design.InterfaceLabel { Layout.fillWidth: true; text: Design.UiText.get("批注关联当前文档版本，不直接替代流程审批。"); wrapMode: Text.Wrap; font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary }
    Repeater {
        model: root.snapshot.notes || []
        delegate: Pane {
            id: card
            required property var modelData
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            padding: 12
            background: Rectangle { color: Design.Theme.selected; radius: Design.Theme.controlRadius }
            contentItem: ColumnLayout {
                spacing: 8
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    text: Design.UiText.get("批注") + " · v" + card.modelData.revision
                    color: Design.Theme.accent; font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium
                }
                Design.InterfaceLabel {
                    visible: !!card.modelData.quote; Layout.fillWidth: true
                    text: card.modelData.quote; textFormat: Text.PlainText; wrapMode: Text.Wrap
                    color: Design.Theme.secondary; font.pixelSize: Design.Theme.bodySize
                }
                Design.SelectableText {
                    Layout.fillWidth: true; text: card.modelData.text
                    textFormat: TextEdit.PlainText; font.pixelSize: Design.Theme.bodySize
                }
                Design.InterfaceLabel {
                    text: Qt.formatDateTime(new Date(card.modelData.createdAt), "yyyy-MM-dd hh:mm")
                    color: Design.Theme.muted; font.pixelSize: Design.Theme.captionSize
                }
                Design.DialogAction {
                    text: Design.UiText.get("引用批注到会话")
                    enabled: root.canQuote && root.priorKey === root.documentKey
                             && !!root.snapshot.digest && !root.snapshot.error
                    onClicked: root.quoteNote(card.modelData)
                }
                Design.InterfaceLabel {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Design.Theme.captionSize
                    color: Design.Theme.secondary
                    text: Design.UiText.get("仅追加到当前会话草稿，不发送、不批准。")
                }
            }
        }
    }
    Design.InterfaceLabel { visible: root.historical; text: Design.UiText.get("历史草稿只读，返回最新版后添加批注。"); color: Design.Theme.secondary; wrapMode: Text.Wrap; Layout.fillWidth: true; font.pixelSize: Design.Theme.captionSize }
    ColumnLayout {
        visible: !root.historical; Layout.fillWidth: true; spacing: 8
        RowLayout {
            visible: !!root.quote; Layout.fillWidth: true
            Design.InterfaceLabel { Layout.fillWidth: true; text: root.quote; textFormat: Text.PlainText; wrapMode: Text.Wrap; color: Design.Theme.secondary; font.pixelSize: Design.Theme.bodySize }
            Design.IconButton { iconName: "close"; tooltip: Design.UiText.get("取消引用"); onClicked: root.quote = "" }
        }
        Design.DialogTextArea {
            id: comment
            Layout.fillWidth: true; Layout.preferredHeight: 96
            placeholderText: Design.UiText.get("批注内容"); Accessible.name: placeholderText
            onTextChanged: root.requestId = ""
        }
        Design.DialogAction {
            text: Design.UiText.get("添加批注")
            enabled: root.controller.teamRuntime.writable && !!root.snapshot.digest && !root.snapshot.error
                     && !!comment.text.trim() && comment.text.length <= 2000 && root.quote.length <= 1000
            onClicked: {
                if (!root.requestId) root.requestId = root.controller.teamRuntime.newRequirementNoteRequestId()
                if (root.controller.teamRuntime.annotateRequirementDocument({id: root.requestId, requirement: root.requirementId,
                        revision: root.revision, digest: root.snapshot.digest, quote: root.quote, text: comment.text.trim()})) {
                    comment.text = ""; root.quote = ""; root.failure = ""; root.refresh()
                } else root.failure = root.controller.teamRuntime.versionError
            }
        }
    }
    Design.InterfaceLabel { visible: !!text; Layout.fillWidth: true; text: Design.UiText.error(root.failure || root.snapshot.error || ""); wrapMode: Text.Wrap; color: Design.Theme.warning; font.pixelSize: Design.Theme.captionSize }
}
