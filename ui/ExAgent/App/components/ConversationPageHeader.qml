pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

Design.ConversationHeaderTitle {
    id: root
    backLabel: Design.UiText.get("返回项目工作台")
    property bool workspaceEnabled: true
    property bool contextEnabled: true
    property string contextLabel: Design.UiText.get("关联会话")
    property bool contextVisible: false
    property bool actionsVisible: false
    property bool deliveryEnabled: false
    property bool progressOpen: false
    property bool projectIndexEnabled: false
    signal projectIndexRequested()
    signal resultsRequested()
    signal progressRequested()
    signal workspaceRequested()
    signal contextRequested()
    signal actionsRequested(var anchor)
    actions: [
        Design.DialogAction { quiet: true; visible: root.projectIndexEnabled && root.lineWidth >= 760; text: Design.UiText.get("项目需求"); onClicked: root.projectIndexRequested() },
        Design.DialogAction { quiet: true; visible: root.deliveryEnabled && root.lineWidth >= 600; text: Design.UiText.get("成果"); onClicked: root.resultsRequested() },
        Design.DialogAction { quiet: true; visible: root.deliveryEnabled; text: Design.UiText.get(root.progressOpen ? "收起" : "进度"); onClicked: root.progressRequested() },
        Design.IconButton { id: moreButton; visible: root.actionsVisible; iconName: "dots"; tooltip: Design.UiText.get("需求操作"); onClicked: root.actionsRequested(moreButton) },
        Design.DialogAction { visible: root.workspaceEnabled && root.lineWidth >= 700; text: Design.UiText.get(root.deliveryEnabled ? "工作区" : "查看工作区"); enabled: root.workspaceEnabled; onClicked: root.workspaceRequested() },
        Design.IconButton { visible: root.workspaceEnabled && root.lineWidth < 700; iconName: "folder"; tooltip: Design.UiText.get("查看工作区"); enabled: root.workspaceEnabled; onClicked: root.workspaceRequested() },
        Design.IconButton { visible: root.contextEnabled && !root.deliveryEnabled; iconName: "sidebar"; iconSize: 20; tooltip: root.contextLabel; checkable: true; checked: root.contextVisible; onClicked: root.contextRequested() }
    ]
}
