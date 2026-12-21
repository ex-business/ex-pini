pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 历史发现复用终端后端，但不占用PTY输入；选中历史先回到原生聊天。
Design.WorkbenchDialog {
    id: root
    required property var backend
    required property string workspace
    signal historyChatRequested(var source)
    title: Design.UiText.get("Agent 历史")
    modal: true; anchors.centerIn: Overlay.overlay
    sizeClass: Design.WorkbenchDialog.Wide
    function refresh() { backend.scan(allWorkspaces.checked ? "" : workspace) }
    standardButtons: Dialog.Close
    onOpened: { refresh(); standardButton(Dialog.Close).text = Design.UiText.get("关闭") }
    onWorkspaceChanged: if (visible) refresh()
    Design.AgentActivityDialog { id: activity; backend: root.backend; workspace: root.workspace }
    contentItem: ColumnLayout {
        spacing: 10
        RowLayout {
            Layout.fillWidth: true
            Design.DialogCheckBox { id: allWorkspaces; text: Design.UiText.get("全部工作区"); onToggled: root.refresh() }
            Item { Layout.fillWidth: true }
            Design.DialogAction { text: Design.UiText.get("刷新"); onClicked: root.refresh() }
            Design.DialogAction { text: Design.UiText.get("Agent 活动与仓库记忆"); enabled: !!root.workspace; onClicked: activity.open() }
        }
        Label { text: Design.UiText.get("选择历史回到聊天；需要交互命令时使用“在终端继续”。"); Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.secondary }
        ListView {
            Layout.fillWidth: true; Layout.preferredHeight: Math.min(360, root.maximumBodyHeight - 110)
            clip: true; reuseItems: true; model: root.backend.history
            Label { visible: parent.count === 0; anchors.centerIn: parent; text: Design.UiText.get("暂无可续接的会话"); color: Design.Theme.secondary }
            delegate: ItemDelegate {
                id: row
                required property var modelData
                width: ListView.view.width; height: 58
                Accessible.name: modelData.agent + " · " + modelData.id
                background: Rectangle { radius: Design.Theme.controlRadius; color: row.hovered ? Design.Theme.hover : "transparent" }
                contentItem: ColumnLayout {
                    Text { text: row.modelData.agent + " · " + row.modelData.id.slice(0, 8); color: Design.Theme.text }
                    Text { text: row.modelData.cwd; Layout.fillWidth: true; elide: Text.ElideMiddle; color: Design.Theme.secondary }
                }
                onClicked: { root.close(); root.historyChatRequested(modelData) }
            }
            ScrollBar.vertical: ScrollBar { width: 5 }
        }
    }
}
