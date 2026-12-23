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
    property bool deliveryEnabled: false
    property bool boardOpen: false
    property bool indexOpen: false
    property bool indexReady: false
    signal indexRequested()
    property bool readingOpen: false
    readonly property bool showTabs: deliveryEnabled && lineWidth >= 810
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
        // 三个入口复用原有主会话、分工和成果页，不重复创建任务或会话。
        Rectangle {
            visible: root.showTabs
            implicitWidth: tabs.implicitWidth + 6
            implicitHeight: 36
            radius: 10
            color: Design.Theme.surface
            RowLayout {
                id: tabs
                anchors.centerIn: parent
                spacing: 2
                Repeater {
                    model: ["主会话", "任务看板", "交付成果"]
                    delegate: AbstractButton {
                        id: tab
                        required property int index
                        required property string modelData
                        readonly property bool current: index === (root.boardOpen ? 1 : root.indexOpen ? 2 : 0)
                        enabled: index !== 2 || root.indexReady
                        Accessible.description: enabled ? "" : Design.UiText.get("独立验收后可查阅本批成果")
                        implicitHeight: 30
                        implicitWidth: Math.max(66, label.implicitWidth + 20)
                        hoverEnabled: true
                        text: Design.UiText.get(modelData)
                        Accessible.name: text
                        Accessible.selected: current
                        onClicked: {
                            if (index === 0 && root.readingOpen) root.backRequested()
                            else if (index === 1 && !root.boardOpen) root.boardRequested()
                            else if (index === 2 && !root.indexOpen) root.indexRequested()
                        }
                        contentItem: Text {
                            id: label
                            text: tab.text
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            font.pixelSize: 13
                            font.weight: tab.current ? Font.DemiBold : Font.Normal
                            color: !tab.enabled ? Design.Theme.muted : tab.current ? Design.Theme.text : Design.Theme.secondary
                        }
                        background: Rectangle {
                            radius: 8
                            color: tab.current ? Design.Theme.background : tab.hovered ? Design.Theme.hover : "transparent"
                            border.color: tab.visualFocus ? Design.Theme.accent : tab.current ? Design.Theme.border : "transparent"
                        }
                    }
                }
            }
        },
        Design.DialogAction {
            quiet: true
            visible: root.deliveryEnabled && !root.showTabs && root.lineWidth >= 600
            text: Design.UiText.get("成果")
            enabled: root.indexReady
            onClicked: if (!root.indexOpen) root.indexRequested()
        },
        Design.DialogAction {
            quiet: true
            visible: root.deliveryEnabled
            text: Design.UiText.get(root.lineWidth < 710 ? (root.progressOpen ? "收起" : "进度") : (root.progressOpen ? "收起协作" : "团队协作")) +
                (root.progressChanges ? Design.UiText.format(root.lineWidth < 560 ? " +%1" : " · %1 项更新", [root.progressChanges]) : "")
            palette.windowText: root.progressChanges ? Design.Theme.accent : Design.Theme.text
            onClicked: root.progressRequested()
        },
        Design.IconButton { id: moreButton; visible: root.actionsVisible; iconName: "dots"; tooltip: Design.UiText.get("需求操作"); onClicked: root.actionsRequested(moreButton) },
        Design.DialogAction { visible: root.workspaceEnabled && root.lineWidth >= 700; text: Design.UiText.get(root.deliveryEnabled ? "工作区" : "查看工作区"); enabled: root.workspaceEnabled; onClicked: root.workspaceRequested() },
        Design.IconButton { visible: root.workspaceEnabled && root.lineWidth < 700; iconName: "folder"; tooltip: Design.UiText.get("查看工作区"); enabled: root.workspaceEnabled; onClicked: root.workspaceRequested() },
        Design.IconButton { visible: root.contextEnabled && !root.deliveryEnabled; iconName: "sidebar"; iconSize: 20; tooltip: root.contextLabel; checkable: true; checked: root.contextVisible; onClicked: root.contextRequested() }
    ]
}
