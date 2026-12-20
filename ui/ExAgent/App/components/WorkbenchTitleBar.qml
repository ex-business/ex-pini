pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

Rectangle {
    id: root
    required property ApplicationWindow windowHandle
    required property WorkspaceController workspace
    required property string sessionTitle
    property string projectHeading
    property bool workspaceOpen: false
    readonly property bool projectMode: !!projectHeading
    signal projectFilesRequested()
    signal projectToolsRequested(Item anchor)
    property real navigationWidth: 375
    property real filesWidth: 0
    property bool arranging: false
    property bool conversationVisible: true
    signal arrangeRequested()
    signal resetRequested()
    signal moveRequested()
    signal sidebarRequested()
    signal filesRequested()
    signal openWorkspaceRequested()
    property bool canOpenWorkspace: true
    signal menuRequested()
    implicitHeight: 36
    color: Design.Theme.sidebar
    Design.TitleBarDragArea {
        anchors.fill: parent
        windowHandle: root.windowHandle
    }
    RowLayout {
        anchors.fill: parent
        spacing: 0
        RowLayout {
            Layout.preferredWidth: root.navigationWidth
            Layout.minimumWidth: Qt.platform.os === "osx" ? 182 : 110
            Layout.maximumWidth: Math.max(Layout.minimumWidth, root.navigationWidth)
            Layout.fillWidth: false
            spacing: 5
            Item { Layout.preferredWidth: Qt.platform.os === "osx" ? 82 : 8 }
            Design.IconButton { iconName: "sidebar"; tooltip: Design.UiText.get("显示或收起导航"); onClicked: root.sidebarRequested(); implicitWidth: 26 }
            Item { Layout.fillWidth: true }
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 12
            Layout.rightMargin: 8
            spacing: 6
            Design.Icon { visible: root.projectMode || !!root.workspace.rootPath; name: "folder"; implicitWidth: 14; implicitHeight: 14 }
            Design.IconButton { visible: !root.projectMode && !root.workspace.rootPath; iconName: "folder"; tooltip: Design.UiText.get("打开目录"); enabled: root.canOpenWorkspace; implicitWidth: 26; onClicked: root.openWorkspaceRequested() }
            Item {
                id: titleSpace
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.fillHeight: true
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.arranging ? Design.UiText.get("拖到边缘拆分，拖到中央合并") : root.projectMode ? root.projectHeading : root.sessionTitle
                    textFormat: Text.PlainText
                    // 按窗口中心对齐，文件页签展开后只在剩余安全区域内移动。
                    width: Math.min(implicitWidth, titleSpace.width)
                    x: root.projectMode ? 0 : Math.max(0, Math.min(titleSpace.width - width,
                        (root.width - width) / 2 - titleSpace.x - titleSpace.parent.x))
                    elide: Text.ElideRight
                    color: Design.Theme.text
                    font.pixelSize: root.projectMode ? 14 : 12
                    font.weight: root.projectMode ? Font.Medium : Font.Normal
                }
            }
            Design.IconButton { visible: root.arranging; iconName: "check"; iconColor: root.arranging ? Design.Theme.accent : Design.Theme.secondary; tooltip: Design.UiText.get(root.arranging ? "完成面板布局" : "调整面板布局"); onClicked: root.arrangeRequested(); implicitWidth: 26 }
            Design.IconButton { visible: root.arranging; iconName: "expand"; tooltip: Design.UiText.get("移动面板"); onClicked: root.moveRequested(); implicitWidth: 26 }
            Design.IconButton { visible: root.arranging; iconName: "refresh"; tooltip: Design.UiText.get("恢复默认布局"); onClicked: root.resetRequested(); implicitWidth: 26 }
            Design.DialogAction {
                visible: root.projectMode
                quiet: true
                enabled: root.workspaceOpen || !!root.workspace.rootPath || root.canOpenWorkspace
                text: Design.UiText.get(root.workspaceOpen ? "关闭文件面板" : "打开工作区")
                onClicked: root.projectFilesRequested()
            }
            Design.IconButton {
                visible: root.projectMode
                iconName: "dots"; tooltip: Design.UiText.get("更多工具")
                onClicked: root.projectToolsRequested(this)
            }
            Design.IconButton { visible: !root.projectMode; iconName: "files"; tooltip: Design.UiText.get("显示或收起文件面板"); onClicked: root.filesRequested(); implicitWidth: 26 }
            Design.IconButton { visible: root.conversationVisible; iconName: "dots"; tooltip: Design.UiText.get("项目会话操作"); onClicked: root.menuRequested(); implicitWidth: 26 }
        }
        Design.WorkspaceTabs { visible: root.filesWidth > 0; Layout.preferredWidth: root.filesWidth; Layout.maximumWidth: root.filesWidth; Layout.fillWidth: false; Layout.fillHeight: true; workspace: root.workspace; windowHandle: root.windowHandle }
    }
    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Design.Theme.divider }
}
