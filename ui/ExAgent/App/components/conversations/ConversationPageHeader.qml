pragma ComponentBehavior: Bound
import QtQuick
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
    property bool deliveryEnabled: false
    property bool boardOpen: false
    property bool indexOpen: false
    property bool indexReady: false
    // 宽窗按钮和窄窗菜单共用验收条件说明，返回会话时不朗读禁用原因。
    readonly property string indexHint: indexReady || indexOpen ? "" : Design.UiText.get("独立验收后可查阅本批成果")
    signal indexRequested()
    signal boardRequested()
    property bool progressOpen: false
    property int progressChanges: 0
    property bool projectIndexEnabled: false
    signal projectIndexRequested()
    signal progressRequested()
    signal workspaceRequested()
    signal contextRequested()
    signal actionsRequested(var anchor)
    actions: [
        Design.DialogAction { quiet: true; visible: root.projectIndexEnabled && root.lineWidth >= 760; text: Design.UiText.get("项目需求"); onClicked: root.projectIndexRequested() },
        // 切换视图保持入口位置，原位可返回会话。窄窗在更多菜单中保留入口。
        Design.DialogAction {
            quiet: true
            visible: root.deliveryEnabled && root.lineWidth >= 600
            text: root.boardOpen ? Design.UiText.get("会话") : Design.UiText.get("看板")
            Accessible.name: root.boardOpen ? Design.UiText.get("返回会话") : Design.UiText.get("任务看板")
            onClicked: root.boardOpen ? root.backRequested() : root.boardRequested()
        },
        Design.DialogAction {
            quiet: true
            visible: root.deliveryEnabled && root.lineWidth >= 600
            text: root.indexOpen ? Design.UiText.get("会话") : Design.UiText.get("成果")
            Accessible.name: root.indexOpen ? Design.UiText.get("返回会话") : Design.UiText.get("交付成果")
            enabled: root.indexOpen || root.indexReady
            Accessible.description: root.indexHint
            onClicked: root.indexOpen ? root.backRequested() : root.indexRequested()
        },
        Rectangle {
            visible: root.deliveryEnabled && root.lineWidth >= 600
            implicitWidth: 1; implicitHeight: 16
            color: Design.Theme.border
            Layout.leftMargin: 5; Layout.rightMargin: 5
        },
        Design.IconButton {
            visible: root.deliveryEnabled
            iconName: "team"; iconSize: 18
            tooltip: Design.UiText.get(root.progressOpen ? "收起协作" : "团队协作") +
                (root.progressChanges ? Design.UiText.format(" · %1 项更新", [root.progressChanges]) : "")
            iconColor: root.progressOpen || root.progressChanges ? Design.Theme.accent : Design.Theme.secondary
            onClicked: root.progressRequested()
            Rectangle {
                visible: root.progressChanges > 0
                anchors.right: parent.right; anchors.top: parent.top
                width: 8; height: 8; radius: 4
                color: Design.Theme.accent
                border.color: Design.Theme.background
            }
        },
        Design.IconButton { visible: root.workspaceEnabled; iconName: "folder"; tooltip: Design.UiText.get("查看工作区"); onClicked: root.workspaceRequested() },
        Design.IconButton { id: moreButton; visible: root.actionsVisible; iconName: "dots"; tooltip: Design.UiText.get("需求操作"); onClicked: root.actionsRequested(moreButton) },
        Design.IconButton { visible: root.contextEnabled && !root.deliveryEnabled; iconName: "sidebar"; iconSize: 20; tooltip: root.contextLabel; checkable: true; checked: root.contextVisible; onClicked: root.contextRequested() }
    ]
}
