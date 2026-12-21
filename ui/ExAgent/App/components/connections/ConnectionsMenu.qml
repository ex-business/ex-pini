pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.Chat
import ExAgent.App as Design

Design.ContextMenu {
    id: root
    required property QtObject controller
    signal mobileRequested()
    signal sharingRequested()
    signal sshRequested()
    signal nodesRequested()
    Design.ContextMenuItem { text: Design.UiText.get("局域网节点"); iconName: "server"; enabled: !!root.controller.lanNodes; onTriggered: root.nodesRequested() }
    Design.ContextMenuItem { text: Design.UiText.get("移动接入"); iconName: "phone"; enabled: !!root.controller.mobile; onTriggered: root.mobileRequested() }
    Design.ContextMenuItem { text: Design.UiText.get("实时共享"); iconName: "connections"; enabled: !!root.controller.mobile; onTriggered: root.sharingRequested() }
    Design.ContextMenuItem { text: Design.UiText.get("SSH 工作区"); iconName: "server"; enabled: !!root.controller.ssh; onTriggered: root.sshRequested() }
}
