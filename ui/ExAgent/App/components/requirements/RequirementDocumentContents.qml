pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

// 长目录独立滚动并复用行项，不能把阅读正文挤出窗口。
ScrollView {
    id: root
    property var entries: []
    signal headingRequested(var entry)
    implicitHeight: Math.min(180, entries.length * Design.Theme.dialogButtonHeight)
    contentWidth: availableWidth
    clip: true
    ListView {
        model: root.entries
        reuseItems: true
        boundsBehavior: Flickable.StopAtBounds
        delegate: Design.DialogAction {
            id: row
            required property var modelData
            width: ListView.view.width
            quiet: true
            text: modelData.title
            onClicked: root.headingRequested(modelData)
            contentItem: Design.InterfaceLabel {
                text: row.text; textFormat: Text.PlainText; elide: Text.ElideRight
                leftPadding: Math.min(3, row.modelData.level) * 12
                verticalAlignment: Text.AlignVCenter
                color: row.modelData.level === 0 ? Design.Theme.text : Design.Theme.secondary
                font.pixelSize: Design.Theme.bodySize
            }
        }
    }
}
