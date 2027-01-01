pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import ExAgent.Chat

Rectangle {
    id: root
    required property var entry
    // 复用列表行时旧菜单不得指向新项目。
    onEntryChanged: if (actions.menuInstance?.visible) actions.menuInstance.close()
    property bool selected
    property bool collapsed
    property bool writable
    signal opened()
    signal toggled()
    signal newChat()
    signal bindFolder()
    signal folderWorkspace()
    signal manageGroup()
    readonly property bool projectGroup: entry.organizationKind === 2 && project
    readonly property bool folderWorkspaceRow: (entry.launch?.provider === "folder.workspace" || entry.launch?.provider === "folder.detached")
    required property var providers
    signal resourceRequested(string provider)
    signal taskRequested(string provider, string title)
    signal moveHere()
    property bool canMove
    readonly property bool group: entry.kind === ProjectNavigator.ProjectRow || entry.kind === ProjectNavigator.WorkspaceRow || entry.kind === ProjectNavigator.UnboundRow
    readonly property bool project: entry.kind === ProjectNavigator.ProjectRow
    readonly property bool expandable: group && !entry.taskWorkflow && !entry.conversationLeaf
    // 保持操作入口位置不动。窄栏的长项目名最多排两行，其余内容可通过悬停查看。
    readonly property real projectHeight: Math.max(42, titleLabel.implicitHeight + 8)
    radius: 10
    Rectangle {
        width: 3; height: Math.min(16, parent.height / 2); radius: 1.5
        anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
        color: Design.Theme.accent
        visible: root.selected
    }
    color: label.down || selected ? Design.Theme.railSelected : tint.highlighted ? Design.Theme.railHover : Qt.alpha(Design.Theme.railHover, 0)
    // 仅过渡底色，不改变布局和点击区域。
    Design.HoverTint on color { id: tint; tracking: hover.hovered && root.visible }
    HoverHandler { id: hover }
    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: root.project ? 2 + (root.entry.depth || 0) * 14 :
            root.entry.depth !== undefined ? 2 + root.entry.depth * 14 : root.entry.workspace ? 17 : 10
        anchors.rightMargin: root.project ? 0 : 4
        spacing: root.project ? 2 : 1
        Design.IconButton {
            navigationButton: true
            rowHighlight: true
            visible: root.expandable
            // 项目文件夹保留开合状态，鼠标经过时仍使用原图标。
            implicitWidth: root.project ? 24 : 32; implicitHeight: 32
            // 用主题矢量图形保留开合差异，避免固定蓝色 SVG 覆盖选中态前景。
            iconColor: Design.Theme.navigationInk(iconName, root.selected || label.down)
            iconSize: root.project ? 18 : 14
            iconName: root.project ? (root.projectGroup ? "workspace" : root.collapsed ? "folder" : "folderOpen") : root.collapsed ? "right" : "down"
            tooltip: Design.UiText.format(root.collapsed ? "展开 %1" : "收起 %1", [root.entry.title])
            onClicked: root.toggled()
        }
        AbstractButton {
            id: label
            Layout.fillWidth: true; Layout.minimumWidth: 0; Layout.fillHeight: true
            ToolTip.visible: hovered && !!hint
            ToolTip.delay: 500
            ToolTip.text: hint ? "<span>" + hint + "</span>" : ""
            readonly property string hint: [
                titleLabel.truncated ? root.entry.title : "",
                root.entry.searchTitle || "",
                root.entry.context || "",
                root.entry.path || "",
                root.entry.branch || "",
                root.entry.launch?.host ? Design.UiText.get("运行主机") + " " + root.entry.launch.host : "",
                root.entry.launch?.task ? Design.UiText.get("关联任务") + " " + root.entry.launch.task : "",
                root.entry.checkpoint?.comment ? Design.UiText.get("进度") + " · "
                    + [Design.UiText.get("待办"), Design.UiText.get("进行中"), Design.UiText.get("待审查"), Design.UiText.get("完成")][root.entry.checkpoint.state]
                    + "\n" + root.entry.checkpoint.comment : ""
            ].filter(Boolean).join("\n").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/\n/g, "<br>")
            Accessible.name: root.entry.title
            onClicked: root.opened()
            contentItem: RowLayout {
                spacing: 6
                Item {
                    visible: !root.project && !root.entry.historySection && !(root.entry.requirementId && !root.entry.conversationLeaf)
                    implicitWidth: 16
                    implicitHeight: implicitWidth

                    Design.Icon {
                        anchors.fill: parent
                        navigation: true
                        color: Design.Theme.navigationInk(name, root.selected || label.down)
                        name: root.entry.requirementId ? "file" : root.entry.conversationLeaf ? (root.entry.iconName || "chat") : root.projectGroup ? "workspace" : root.entry.kind === ProjectNavigator.UnboundRow ? "files" : root.project ? "folder" : root.group ? "branch" : "chat"
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 2
                    Text {
                        id: titleLabel
                        textFormat: Text.PlainText
                        Layout.fillWidth: true; Layout.minimumWidth: 0; elide: Text.ElideRight
                        maximumLineCount: root.project && !root.entry.context ? 2 : 1
                        wrapMode: maximumLineCount === 2 ? Text.Wrap : Text.NoWrap
                        // 只差一两个字就能排满时，给末行留出约三个汉字，避免项目名末字悬空。
                        FontMetrics { id: metrics; font: titleLabel.font }
                        readonly property real overflow: maximumLineCount === 2 ? metrics.advanceWidth(text) - width : 0
                        rightPadding: overflow > 0 && width > 6 * font.pixelSize ?
                            Math.max(0, 3 * font.pixelSize - overflow) : 0
                        text: root.entry.kind === ProjectNavigator.UnboundRow ? Design.UiText.get(root.entry.title) : (root.entry.compactTitle || root.entry.title)
                        font.family: Design.Theme.font; font.pixelSize: Design.Theme.bodySize; font.weight: root.project ? Font.Medium : Font.Normal
                        color: root.selected || label.down ? Design.Theme.railSelectedText : Design.Theme.railText
                    }
                    Text { visible: !!root.entry.context; Layout.fillWidth: true; text: root.entry.context || ""; elide: Text.ElideMiddle; font.pixelSize: Design.Theme.captionSize; color: root.selected || label.down ? Design.Theme.railSelectedText : Design.Theme.railSecondary }
                }
            }
        }
        Design.IconButton {
            navigationButton: true
            rowHighlight: true
            id: actions
            visible: root.group && root.writable && root.entry.kind !== ProjectNavigator.UnboundRow
            // 给操作按钮保留固定位置，避免文件名在悬停时重新截断。
            Layout.preferredWidth: root.project ? 24 : 32
            // 整行停留后淡入；直接指向操作槽、键盘聚焦时立即显示，避免点击透明按钮。
            readonly property bool direct: actions.hovered || actions.activeFocus || !!menuInstance?.visible
            opacity: direct || tint.highlighted ? 1 : 0
            Behavior on opacity {
                enabled: !actions.direct && tint.highlighted && Design.Theme.motionEnabled && Design.InteractionMotion.allowed
                NumberAnimation { duration: 80; easing.type: Easing.OutQuad }
            }
            implicitWidth: 32; implicitHeight: 32
            tooltip: root.entry.title + "操作"; iconName: "dots"
            // 大部分需求和任务行没有操作菜单，按需创建，避免每次展开树都构建插件入口和阴影。
            property var menuInstance: null
            onClicked: {
                if (!menuInstance) menuInstance = menuFactory.createObject(actions)
                if (menuInstance) menuInstance.popup()
            }
            Component {
                id: menuFactory
                Design.ContextMenu {
                    id: menu
                    Design.ContextMenuItem { text: Design.UiText.get("在此新建项目会话"); iconName: "new"; onTriggered: root.newChat() }
                    Design.ContextMenuItem { visible: root.project && !root.projectGroup; height: visible ? implicitHeight : 0; text: "添加工作区…"; iconName: "folder"; onTriggered: root.bindFolder() }
                    Design.ContextMenuItem { visible: root.project && (root.projectGroup || !!root.entry.detachedFolders); height: visible ? implicitHeight : 0; text: "文件夹工作区…"; iconName: "folder"; onTriggered: root.folderWorkspace() }
                    Design.ContextMenuItem { iconName: "settings"; visible: root.projectGroup; height: visible ? implicitHeight : 0; text: "管理项目组…"; onTriggered: root.manageGroup() }
                    Instantiator {
                        model: root.group && !root.projectGroup && !root.folderWorkspaceRow && !root.entry.retainedOnly ? root.providers : []
                        delegate: Design.ContextMenuItem {
                            required property var modelData
                            text: modelData.title + "…"
                            onTriggered: root.taskRequested(modelData.id, modelData.title)
                        }
                        onObjectAdded: (index, object) => menu.insertItem(index + 1, object)
                        onObjectRemoved: (index, object) => menu.removeItem(object)
                    }
                    Instantiator {
                        model: root.group && !root.projectGroup && !root.folderWorkspaceRow && !root.entry.retainedOnly ? root.providers.filter(p => p.resources) : []
                        delegate: Design.ContextMenuItem {
                            required property var modelData
                            text: "工作树资源管理器…"
                            onTriggered: root.resourceRequested(modelData.id)
                        }
                        onObjectAdded: (index, object) => menu.addItem(object)
                        onObjectRemoved: (index, object) => menu.removeItem(object)
                    }
                    Design.ContextMenuItem { enabled: root.canMove; text: "将当前聊天移到这里"; onTriggered: root.moveHere() }
                }
            }
        }
    }
}
