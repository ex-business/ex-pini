pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.Chat
import ExAgent.App as Design

ListView {
    id: root
    required property WorkspaceController workspace
    property ApplicationWindow windowHandle: null
    orientation: ListView.Horizontal
    clip: true
    spacing: 2
    model: workspace.tabs
    // 切换文件时确保当前页签进入视口。
    Connections {
        target: root.workspace
        function onPreviewChanged() { Qt.callLater(() => root.positionViewAtIndex(root.workspace.activeTab, ListView.Contain)) }
    }
    rightMargin: contentWidth > width ? 32 : 0
    Design.IconButton {
        parent: root
        z: 3; x: root.width - width; y: 0
        visible: root.contentWidth > root.width
        iconName: "dots"; tooltip: Design.UiText.get("所有打开的文件")
        onClicked: tabMenu.popup()
        Design.ContextMenu {
            id: tabMenu
            Instantiator {
                model: root.workspace.tabs
                delegate: Design.ContextMenuItem {
                    required property var modelData
                    required property int index
                    text: modelData.path || modelData.name
                    onTriggered: root.workspace.selectTab(index)
                }
                onObjectAdded: (index, item) => tabMenu.insertItem(index, item)
                onObjectRemoved: (index, item) => tabMenu.removeItem(item)
            }
        }
    }
    delegate: Rectangle {
        id: tab
        required property var modelData
        required property int index
        width: Math.min(190, label.implicitWidth + 62)
        height: root.height
        radius: Design.Theme.controlRadius
        color: root.workspace.activeTab === index ? Design.Theme.background : "transparent"
        MouseArea { id: tabMouse; hoverEnabled: true; anchors.fill: parent; onClicked: root.workspace.selectTab(tab.index); onDoubleClicked: root.workspace.pinTab(tab.index) }
        ToolTip.visible: tabMouse.containsMouse
        ToolTip.text: tab.modelData.path || tab.modelData.name
        Design.Icon { x: 8; anchors.verticalCenter: parent.verticalCenter; width: 13; height: 13; name: "file" }
        Text { id: label; x: 28; width: parent.width - 58; anchors.verticalCenter: parent.verticalCenter; text: (tab.modelData.state===EditorDocument.Conflict ? "! " : tab.modelData.state===EditorDocument.Modified ? "• " : "") + tab.modelData.name; font.pixelSize: Design.Theme.captionSize; font.italic: tab.modelData.tabMode === 1; color: Design.Theme.text; elide: Text.ElideMiddle }
        Design.IconButton { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; implicitWidth: 32; implicitHeight: 32; iconSize: 16; iconName: "close"; tooltip: Design.UiText.get("关闭") + " " + tab.modelData.name; onClicked: root.workspace.closeTab(tab.index) }
    }
    // ListView 本身覆盖了右侧标题栏；仅把可见页签以外的留白交给窗口手势。
    Design.TitleBarDragArea {
        parent: root
        x: Math.max(0, Math.min(root.width, root.originX + root.contentWidth - root.contentX))
        width: Math.max(0, root.width - x)
        height: root.height - 3
        windowHandle: root.windowHandle
    }
    ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded; height: 3 }
}
