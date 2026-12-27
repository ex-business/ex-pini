pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Item {
    id: root
    required property var summary
    signal fileRequested(string path)
    implicitHeight: 36
    Button {
        id: chip
        transform: Design.PressFeedback { button: chip }
        anchors.centerIn: parent
        implicitHeight: 34
        implicitWidth: labels.implicitWidth + 26
        Accessible.name: "查看 " + (root.summary.fileCount || 0) + " 个变更文件"
        onClicked: changes.open()
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        background: Rectangle { radius: Design.Theme.controlRadius; color: Design.Theme.background; border.color: Design.Theme.border }
        contentItem: RowLayout {
            id: labels
            spacing: 4
            Text { text: (root.summary.fileCount || 0) + " 个文件已更改"; color: Design.Theme.muted; font.pixelSize: Design.Theme.bodySize }
            Text { text: "+" + (root.summary.added || 0); color: Design.Theme.tokens.diffAdded; font.pixelSize: Design.Theme.bodySize }
            Text { text: "−" + (root.summary.removed || 0); color: Design.Theme.danger; font.pixelSize: Design.Theme.bodySize }
        }
    }
    Design.WorkbenchDialog {
        id: changes
        parent: Overlay.overlay
        title: Design.UiText.get("变更文件")
        sizeClass: Design.WorkbenchDialog.Wide
        anchors.centerIn: Overlay.overlay
        modal: true
        standardButtons: Dialog.Close
        contentItem: ScrollView {
            id: body
            clip: true
            contentWidth: availableWidth
            Design.ChangedFilesCard {
                id: files
                width: body.availableWidth
                files: root.summary.files || []
                onFileRequested: (path) => { changes.close(); root.fileRequested(path) }
            }
        }
    }
}
