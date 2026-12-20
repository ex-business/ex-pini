pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

Design.ContextMenu {
    id: menu
    required property QtObject directory
    signal chosen(string teamId)
    signal manageRequested()
    property var teams: []
    property string failure: ""

    // 只展示目录快照，展开和取消都不触碰当前会话、项目或输入草稿。
    function present(anchor) {
        if (!directory.data.teams?.length || directory.error) directory.reload()
        failure = directory.error || ""
        teams = failure ? [] : (directory.data.teams || []).filter(t => !!t.id)
        popup(anchor, anchor.width + 6, 0)
    }

    Instantiator {
        model: menu.teams
        delegate: Design.ContextMenuItem {
            required property var modelData
            text: modelData.name
            iconName: "chat"
            onTriggered: menu.chosen(modelData.id)
        }
        onObjectAdded: (index, object) => menu.insertItem(index, object)
        onObjectRemoved: (index, object) => menu.removeItem(object)
    }
    Design.ContextMenuItem {
        visible: !!menu.failure
        enabled: false
        text: Design.UiText.error(menu.failure)
    }
    MenuSeparator {
        visible: !!menu.failure || menu.teams.length > 0
        implicitHeight: visible ? 9 : 0
        contentItem: Rectangle { implicitHeight: 1; color: Design.Theme.tokens.menuBorder }
    }
    Design.ContextMenuItem {
        text: Design.UiText.get("管理团队")
        iconName: "settings"
        onTriggered: menu.manageRequested()
    }
}
