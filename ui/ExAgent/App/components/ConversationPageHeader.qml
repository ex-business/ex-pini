pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Design.ConversationHeaderTitle {
    id: root
    backLabel: Design.UiText.get("返回项目工作台")
    property bool workspaceEnabled: true
    property bool contextEnabled: true
    property string contextLabel: Design.UiText.get("关联会话")
    property bool contextVisible: false
    property bool actionsVisible: false
    signal workspaceRequested()
    signal contextRequested()
    signal actionsRequested(var anchor)
    actions: [
        Design.IconButton { id: moreButton; visible: root.actionsVisible; iconName: "dots"; tooltip: Design.UiText.get("需求操作"); onClicked: root.actionsRequested(moreButton) },
        Design.DialogAction { visible: root.workspaceEnabled && root.width >= 700; text: Design.UiText.get("查看工作区"); enabled: root.workspaceEnabled; onClicked: root.workspaceRequested() },
        Design.IconButton { visible: root.workspaceEnabled && root.width < 700; iconName: "folder"; tooltip: Design.UiText.get("查看工作区"); enabled: root.workspaceEnabled; onClicked: root.workspaceRequested() },
        Design.IconButton { visible: root.contextEnabled; iconName: "sidebar"; iconSize: 20; tooltip: root.contextLabel; checkable: true; checked: root.contextVisible; onClicked: root.contextRequested() }
    ]
}
