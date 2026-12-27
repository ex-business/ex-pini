pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Item {
    id: root
    signal promptSelected(string prompt)
    signal previewRequested()
    readonly property bool compact: height < 260
    ColumnLayout {
        anchors.centerIn: parent
        width: Math.max(0, Math.min(parent.width - 32, 560))
        spacing: root.compact ? 4 : 14
        Design.BrandMark {
            visible: !root.compact
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: 64
            Layout.preferredHeight: 64
        }
        Text {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: root.compact ? 0 : 9
            Layout.fillWidth: true; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter
            text: Design.UiText.get("一起把想法变成代码")
            color: Design.Theme.text
            font.family: Design.Theme.font
            font.pixelSize: root.compact ? Design.Theme.pageTitleSize : Design.Theme.displaySize
            font.weight: Font.DemiBold
        }
        Text {
            Layout.alignment: Qt.AlignHCenter
            visible: root.height >= 154
            Layout.fillWidth: true; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter
            text: Design.UiText.get("从一个问题、一段代码，或一个新想法开始。")
            color: Design.Theme.secondary
            font.pixelSize: Design.Theme.bodySize
        }
        GridLayout {
            columns: root.width < 420 ? 1 : 3
            visible: root.height >= (columns === 1 ? 330 : 220)
            Layout.fillWidth: true
            Layout.topMargin: root.compact ? 2 : 19
            Layout.alignment: Qt.AlignHCenter
            rowSpacing: 8; columnSpacing: 10
            Repeater {
                model: ["解释项目结构", "帮我检查代码", "一起设计新功能"]
                delegate: Button {
                    id: suggestion
                    required property string modelData
                    Layout.fillWidth: true
                    text: Design.UiText.get(modelData)
                    onClicked: root.promptSelected(modelData)
                    background: Rectangle { radius: Design.Theme.messageRadius; color: suggestion.hovered ? Design.Theme.hover : "transparent"; border.color: Design.Theme.border }
                    contentItem: Text { text: suggestion.text; color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize; horizontalAlignment: Text.AlignHCenter }
                    padding: root.compact ? 6 : 12
                }
            }
        }
        Button {
            id: previewButton
            visible: Design.WorkbenchPreferences.developerMode === 1
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: 4
            text: Design.UiText.get("预览消息样式") + "  →"
            flat: true
            onClicked: root.previewRequested()
            contentItem: Text { text: previewButton.text; color: previewButton.hovered ? Design.Theme.text : Design.Theme.muted; font.pixelSize: Design.Theme.captionSize }
            background: Item {}
        }
    }
}
