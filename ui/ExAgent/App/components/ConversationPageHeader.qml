pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 三类项目会话共享页头尺寸；动作只发信号，归属、授权与导航仍由原宿主处理。
Pane {
    id: root
    required property string title
    property string subtitle: ""
    property bool workspaceEnabled: true
    property bool contextEnabled: true
    property string contextLabel: Design.UiText.get("关联会话")
    property bool contextVisible: false
    property bool actionsVisible: false
    signal backRequested()
    signal workspaceRequested()
    signal contextRequested()
    signal actionsRequested(var anchor)
    implicitHeight: 72
    padding: 16
    background: Rectangle {
        color: Design.Theme.background
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Design.Theme.border }
    }
    contentItem: RowLayout {
        spacing: 12
        Design.IconButton { iconName: "back"; tooltip: Design.UiText.get("返回项目工作台"); onClicked: root.backRequested() }
        ColumnLayout {
            Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 4
            Label { Layout.fillWidth: true; visible: !!root.subtitle; text: root.subtitle; textFormat: Text.PlainText; elide: Text.ElideRight; font.pixelSize: 12; color: Design.Theme.secondary }
            Label { Layout.fillWidth: true; text: root.title; textFormat: Text.PlainText; elide: Text.ElideRight; font.pixelSize: 18; font.weight: Font.Medium; color: Design.Theme.text }
        }
        Design.IconButton { id: actions; visible: root.actionsVisible; iconName: "dots"; tooltip: Design.UiText.get("需求操作"); onClicked: root.actionsRequested(actions) }
        Design.DialogAction { visible: root.width >= 700; text: Design.UiText.get("查看工作区"); enabled: root.workspaceEnabled; onClicked: root.workspaceRequested() }
        Design.IconButton { visible: root.width < 700; iconName: "folder"; tooltip: Design.UiText.get("查看工作区"); enabled: root.workspaceEnabled; onClicked: root.workspaceRequested() }
        Design.IconButton { visible: root.contextEnabled; iconName: "sidebar"; iconSize: 20; tooltip: root.contextLabel; checkable: true; checked: root.contextVisible; onClicked: root.contextRequested() }
    }
}
