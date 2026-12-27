pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 导航只管理显示意图，文件加载和编辑状态仍由工作区控制器负责。
RowLayout {
    id: root
    property int mode: 0
    property bool hasPreview: false
    property bool hasWorkspace: false
    signal modeRequested(int value)
    signal locateRequested()
    spacing: 4
    Repeater {
        model: ["文件", "预览", "变更"]
        delegate: Button {
            id: tabButton
            required property int index
            required property string modelData
            Layout.fillWidth: true
            text: Design.UiText.get(modelData)
            enabled: index === 0 || (index === 1 ? root.hasPreview : root.hasWorkspace)
            implicitHeight: 32
            onClicked: root.modeRequested(index)
            contentItem: Text { text: tabButton.text; font.pixelSize: Design.Theme.captionSize; color: tabButton.enabled ? Design.Theme.text : Design.Theme.muted; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter }
            background: Rectangle { radius: Design.Theme.controlRadius; color: root.mode === tabButton.index ? Design.Theme.selected : tabButton.hovered ? Design.Theme.hover : "transparent" }
        }
    }
    Design.IconButton { iconName: "search"; tooltip: Design.UiText.get("定位当前文件"); enabled: root.hasPreview; onClicked: root.locateRequested() }
}
