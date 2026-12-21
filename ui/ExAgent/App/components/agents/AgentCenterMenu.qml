pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.Chat
import ExAgent.App as Design

Design.ContextMenu {
    id: root
    required property QtObject controller
    signal teamRequested()
    signal historyRequested()
    signal settingsRequested()
    signal activityRequested()
    signal botsRequested()
    signal supervisionRequested()
    Design.ContextMenuItem { text: Design.UiText.get("Agent 历史"); iconName: "clock"; onTriggered: root.historyRequested() }
    Design.ContextMenuItem { text: Design.UiText.get("账号与模型设置"); iconName: "settings"; onTriggered: root.settingsRequested() }
    Design.ContextMenuItem { text: Design.UiText.get("执行与审批"); iconName: "activity"; onTriggered: root.activityRequested() }
}
