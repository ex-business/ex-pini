pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import ExAgent.Chat

// 队列与当前草稿分开。切换会话时丢弃编辑器的临时状态，不更改已经排队的内容。
ColumnLayout {
    id: root
    required property QtObject agent
    required property string session
    readonly property var pending: agent.followUps
    readonly property var receipt: agent.guidance
    property string editing: ""
    property string editingSession: ""
    function endEdit() {
        if (editingSession && agent) agent.editPending(editingSession, "")
        editingSession = ""
        editing = ""
        edit.text = ""
    }
    Component.onDestruction: if (editingSession && agent) agent.editPending(editingSession, "")
    property string dismissed: ""
    onSessionChanged: { if (editingSession) endEdit(); dismissed = "" }
    onPendingChanged: if (editing && !pending.some(item => item.id === editing)) endEdit()
    spacing: 2
    visible: pending.length > 0 || (!!receipt.id && dismissed !== receipt.id)
    RowLayout {
        id: receiptRow
        Layout.fillWidth: true
        visible: !!root.receipt.id && root.dismissed !== root.receipt.id
        Label {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            font.pixelSize: Design.Theme.captionSize
            textFormat: Text.PlainText
            elide: Text.ElideRight
            text: Design.UiText.get(["", "引导发送中", "已接收引导", "引导被拒绝", "引导结果未知，请核对后再发送"][root.receipt.state] || "引导") + " · " + (root.receipt.text || "")
            color: root.receipt.state > 2 ? Design.Theme.warning : Design.Theme.accent
            ToolTip.visible: receiptHover.hovered
            ToolTip.text: text.replace(/&/g, "&amp;").replace(/</g, "&lt;")
            HoverHandler { id: receiptHover }
        }
        Design.IconButton {
            visible: root.receipt.state !== 1
            tooltip: Design.UiText.get("关闭")
            iconName: "close"
            onClicked: root.dismissed = root.receipt.id
        }
    }
    RowLayout {
        visible: root.pending.length > 0 && !root.agent.busy
        Layout.fillWidth: true
        Label { Layout.fillWidth: true; color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize; text: Design.UiText.get("队列已暂停") }
        Design.DialogAction {
            quiet: true
            enabled: !root.editing
            text: Design.UiText.get("继续队列")
            onClicked: root.agent.resumeInstructions(root.session)
        }
    }
    ScrollView {
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(112, entries.implicitHeight)
        visible: root.pending.length > 0
        contentWidth: availableWidth
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        ColumnLayout {
            id: entries
            width: parent.width
            spacing: 2
            Repeater {
                model: root.pending
                RowLayout {
                    id: row
                    required property var modelData
                    required property int index
                    Layout.fillWidth: true
                    spacing: 4
                    Label { text: Design.UiText.get("排队") + " " + (row.index + 1); font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary }
                    // 只展示队列提供的图片数量，不从编辑器或当前草稿推断附件。
                    RowLayout {
                        visible: row.modelData.imageCount > 0
                        spacing: 3
                        Design.Icon { name: "image"; color: Design.Theme.accent; implicitWidth: 14; implicitHeight: 14 }
                        Design.InterfaceLabel {
                            text: Design.UiText.format("%1 张图片", [row.modelData.imageCount || 0])
                            font.pixelSize: Design.Theme.captionSize
                            color: Design.Theme.accent
                        }
                    }
                    Label {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: row.modelData.text
                        textFormat: Text.PlainText
                        maximumLineCount: 1
                        elide: Text.ElideRight
                        font.pixelSize: Design.Theme.bodySize
                        color: Design.Theme.text
                    }
                    Design.DialogAction {
                        quiet: true
                        text: Design.UiText.get(row.modelData.imageCount > 0 ? "编辑文字" : "编辑")
                        onClicked: {
                            if (!root.agent.editPending(root.session, row.modelData.id)) return
                            root.editingSession = root.session
                            root.editing = row.modelData.id
                            edit.text = row.modelData.text
                            edit.forceActiveFocus()
                        }
                    }
                    Design.DialogAction {
                        quiet: true
                        text: Design.UiText.get("撤回")
                        onClicked: root.agent.changeInstruction(root.session, row.modelData.id, "", true)
                    }
                }
            }
        }
    }
    RowLayout {
        visible: !!root.editing
        Layout.fillWidth: true
        TextArea {
            id: edit
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredHeight: 56
            clip: true
            wrapMode: TextEdit.Wrap
            Accessible.name: Design.UiText.get("编辑排队指令")
        }
        Design.DialogAction { quiet: true; text: Design.UiText.get("取消"); onClicked: root.endEdit() }
        Design.DialogAction {
            primary: true
            enabled: !!edit.text.trim() && edit.text.length <= 8192
            text: Design.UiText.get("保存")
            onClicked: if (root.agent.changeInstruction(root.session, root.editing, edit.text, false)) root.endEdit()
        }
    }
}
