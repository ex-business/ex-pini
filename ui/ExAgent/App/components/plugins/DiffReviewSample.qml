pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ExAgent.App as Design

// 示例完全由界面持有，不接入真实差异、会话、草稿或派发接口。
ColumnLayout {
    id: sample
    objectName: "diffReviewSample"
    required property Design.PluginPreviewGuide guide
    property string savedNote: ""
    property bool editing: false
    property bool reviewing: false
    readonly property color added: Design.Theme.success
    readonly property color removed: Design.Theme.danger
    spacing: 14
    signal revealComment()
    function editNote() {
        input.text = savedNote
        reviewing = false
        editing = true
        input.forceActiveFocus()
        Qt.callLater(() => sample.revealComment())
    }
    function saveNote() {
        if (!input.text.trim()) return
        savedNote = input.text.trim()
        editing = false
        verify.forceActiveFocus()
        Qt.callLater(() => sample.revealComment())
    }

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: content.implicitHeight + 2
        radius: 12
        color: Design.Theme.surface
        border.color: Design.Theme.border
        ColumnLayout {
            id: content
            anchors.fill: parent
            anchors.margins: 1
            spacing: 0
            RowLayout {
                Layout.fillWidth: true
                Layout.margins: 12
                spacing: 8
                Design.Icon { name: "file" }
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    text: "style.css"
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                    color: Design.Theme.text
                }
                Design.InterfaceLabel { text: "+2"; color: sample.added }
                Design.InterfaceLabel { text: "−1"; color: sample.removed }
            }
            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.divider }
            Repeater {
                model: [".hero-button:focus-visible {", "−  outline: none;", "+  outline: 3px solid #345BFF;", "+  outline-offset: 3px;", "}"]
                delegate: Rectangle {
                    id: diffRow
                    required property int index
                    required property string modelData
                    readonly property bool highlighted: index === 2
                    readonly property color ink: index === 1 ? sample.removed : index === 2 || index === 3 ? sample.added : Design.Theme.text
                    Layout.fillWidth: true
                    implicitHeight: Math.max(34, codeLine.implicitHeight + 6)
                    color: index === 1 || index === 2 || index === 3 ? Qt.alpha(ink, highlighted ? 0.15 : 0.075) : "transparent"
                    Rectangle {
                        width: 3
                        height: parent.height
                        visible: diffRow.highlighted
                        color: sample.added
                    }
                    RowLayout {
                        id: codeLine
                        anchors.verticalCenter: parent.verticalCenter
                        x: 10
                        width: parent.width - 20
                        spacing: 9
                        Design.InterfaceLabel {
                            text: String(diffRow.index + 16)
                            font.family: Design.Theme.monoFont
                            color: Design.Theme.secondary
                            font.pixelSize: Design.Theme.captionSize
                        }
                        Design.InterfaceLabel {
                            Layout.fillWidth: true
                            text: diffRow.modelData
                            textFormat: Text.PlainText
                            font.family: Design.Theme.monoFont
                            font.pixelSize: Design.Theme.bodySize
                            wrapMode: Text.Wrap
                            color: diffRow.ink
                        }
                        Design.IconButton {
                            id: addNote
                            visible: diffRow.highlighted
                            iconName: sample.savedNote ? "edit" : "plus"
                            iconSize: 16
                            iconColor: Design.Theme.accentForeground
                            background: Rectangle {
                                color: Design.Theme.accent
                                radius: 7
                                border.color: addNote.visualFocus ? Design.Theme.text : "transparent"
                            }
                            tooltip: sample.guide.label("批注第 18 行", "Comment on line 18")
                            onClicked: {
                                if (sample.editing) input.forceActiveFocus()
                                else sample.editNote()
                            }
                        }
                    }
                }
            }
            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.divider }
            RowLayout {
                Layout.fillWidth: true
                Layout.margins: 15
                spacing: 14
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    color: Design.Theme.secondary
                    wrapMode: Text.Wrap
                    text: sample.guide.label("Tab 焦点效果", "Tab focus")
                }
                Rectangle {
                    // 只演示焦点框的几何关系，避免把样例渲染成可执行按钮。
                    implicitWidth: focusCaption.implicitWidth + 32
                    implicitHeight: focusCaption.implicitHeight + 22
                    color: "transparent"
                    radius: 12
                    border.color: Design.Theme.accent
                    border.width: 3
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 6
                        radius: 7
                        color: Design.Theme.accent
                        Design.InterfaceLabel {
                            id: focusCaption
                            anchors.centerIn: parent
                            color: Design.Theme.accentForeground
                            text: sample.guide.label("开始使用", "Get started")
                        }
                    }
                }
            }
        }
    }
    Design.DialogAction {
        visible: !sample.editing && !sample.savedNote
        primary: true
        text: sample.guide.label("试写第 18 行批注", "Try a line 18 comment")
        onClicked: sample.editNote()
    }
    Rectangle {
        id: comment
        // 跟随编辑、保存及核对步骤，输入内容本身不触发位移动画。
        transform: Design.EntranceMotion {
            id: noteMotion; targetItem: comment
            contentKey: sample.editing ? "edit" : sample.reviewing ? "review" : "saved"
        }
        opacity: noteMotion.contentOpacity
        visible: sample.editing || !!sample.savedNote
        Layout.fillWidth: true
        implicitHeight: activity.implicitHeight + 28
        color: Design.Theme.surface
        border.color: sample.editing ? Design.Theme.accent : Design.Theme.border
        radius: 12
        ColumnLayout {
            id: activity
            anchors.fill: parent
            anchors.margins: 14
            spacing: 9
            RowLayout {
                Layout.fillWidth: true
                Design.Icon { name: "chat"; color: Design.Theme.accent }
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    color: Design.Theme.text
                    wrapMode: Text.Wrap
                    font.weight: Font.Medium
                    text: sample.editing ? sample.guide.label("第 18 行 · 编辑批注", "Line 18 · Edit comment")
                        : sample.guide.label("第 18 行 · 已保存，未发送", "Line 18 · Saved, not sent")
                }
                Design.IconButton {
                    visible: !sample.editing
                    iconName: "edit"
                    tooltip: Design.UiText.get("编辑")
                    onClicked: sample.editNote()
                }
            }
            Design.DialogInput {
                id: input
                objectName: "previewCommentInput"
                visible: sample.editing
                Layout.fillWidth: true
                maximumLength: 1500
                placeholderText: Design.UiText.get("输入批注")
                Accessible.name: placeholderText
                onAccepted: sample.saveNote()
            }
            Design.InterfaceLabel {
                visible: !sample.editing
                Layout.fillWidth: true
                text: sample.savedNote
                textFormat: Text.PlainText
                color: Design.Theme.text
                wrapMode: Text.Wrap
            }
            Design.InterfaceLabel {
                visible: sample.reviewing
                text: sample.guide.label("接收方示例 · Codex。预览到此结束，关闭页面后清空批注。", "Example recipient · Codex. Nothing will be sent. The comment clears on exit.")
                Layout.fillWidth: true
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Design.Theme.secondary
            }
            Flow {
                Layout.fillWidth: true
                spacing: 8
                Design.DialogAction {
                    visible: sample.editing
                    text: Design.UiText.get("取消")
                    onClicked: { input.clear(); sample.editing = false }
                }
                Design.DialogAction {
                    visible: sample.editing
                    primary: true
                    enabled: !!input.text.trim()
                    text: Design.UiText.get("保存批注")
                    onClicked: sample.saveNote()
                }
                Design.DialogAction {
                    id: verify
                    visible: !sample.editing
                    text: sample.reviewing ? sample.guide.label("返回批注", "Back to comment") : sample.guide.label("核对发送", "Review recipient")
                    onClicked: {
                        sample.reviewing = !sample.reviewing
                        Qt.callLater(() => sample.revealComment())
                    }
                }
            }
        }
    }
}
