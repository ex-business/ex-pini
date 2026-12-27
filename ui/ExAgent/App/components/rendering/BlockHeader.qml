pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

// 块操作集中在明确命名的菜单；只改视图，不取消后台任务。
Item {
    id: header
    required property var block
    function windowBlock() {
        if (detached || controller.previewMode) return block
        return Object.assign({}, block, {threadSession: controller.currentSessionId})
    }
    required property var viewState
    required property QtObject controller
    property var outerWheel: null
    function prepareDisclosure() { if (outerWheel) outerWheel.view.beginContentDisclosure() }
    function toggleExpanded() {
        prepareDisclosure()
        // 在当前阅读位置展开，不让列表的自动跟随把标题推离视口。
        const view = format && !detached ? outerWheel?.view : null
        const row = view?.holdInstructionHeader && view.selectionDocument ? view.itemAtIndex(view.selectionDocument.orderOf(parent.messageId)) : null
        const before = row ? row.mapToItem(view, 0, 0).y : 0
        const opening = !expanded
        controller.blockViews.setExpanded(block.blockId, opening ? BlockViewRegistry.Expanded : BlockViewRegistry.Collapsed)
        if (row && expanded === opening) view.holdInstructionHeader(parent.messageId, before, opening)
    }
    property string format: ""
    property bool compact: false
    Design.FlowDisclosure {
        anchors.left: parent.left; anchors.right: parent.right; anchors.rightMargin: 40
        visible: !!header.format && !header.detached
        label: header.format; expanded: header.expanded
        onClicked: header.toggleExpanded()
    }
    property bool detached: false
    property bool hovered: false
    readonly property bool expanded: viewState.expansion === BlockViewRegistry.Expanded
    implicitHeight: compact ? 38 : format ? 34 : 30
    // 格式标题独占左侧，操作菜单固定占用右侧槽位，避免隐藏标题后的布局挤到原点。
    RowLayout {
        width: header.compact || (!!header.format && !header.detached) ? 32 : header.width
        anchors.right: parent.right
        anchors.rightMargin: header.compact ? 110 : 0
        y: header.compact ? 3 : 0
        height: 30
        spacing: 8
        opacity: !header.compact || header.hovered || actions.activeFocus || menu.opened ? 1 : 0
        Text {
            visible: !header.compact && (!header.format || header.detached)
            Layout.fillWidth: true; elide: Text.ElideRight
            text: header.format || header.block.title || Design.BlockRendererRegistry.labelFor(Number(header.block.rendererKind))
            color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize
            DragHandler { target: null; enabled: !header.detached; onActiveChanged: if (active) header.controller.blockViews.detach(header.windowBlock()) }
        }
        Design.IconButton {
            visible: !header.format && !header.compact && !header.detached && header.viewState.placement === BlockViewRegistry.Inline
            iconName: "right"
            rotation: header.expanded ? 90 : 0
            Design.DisclosureRotation on rotation {}
            tooltip: header.expanded ? "收起内容" : "展开内容"
            implicitWidth: 32; implicitHeight: 32
            onClicked: header.toggleExpanded()
        }
        Design.IconButton {
            id: actions
            iconName: "more"
            tooltip: "内容操作"
            Accessible.name: tooltip
            Layout.preferredWidth: 32; Layout.preferredHeight: 32
            onClicked: menu.popup(actions, Math.min(0, actions.width - menu.width), actions.height + 3)
        }
    }
    Design.ContextMenu {
        id: menu
        Design.ContextMenuItem { text: header.expanded ? "收起内容" : "展开内容"; iconName: header.expanded ? "minus" : "plus"; visible: !header.detached && header.viewState.placement === BlockViewRegistry.Inline; onTriggered: header.toggleExpanded() }
        Design.ContextMenuItem { text: header.detached ? "放回聊天" : header.viewState.placement === BlockViewRegistry.Windowed ? "显示独立窗口" : "在独立窗口打开"; iconName: "expand"; onTriggered: { if (header.detached) header.controller.blockViews.reattach(header.block.blockId); else header.controller.blockViews.detach(header.windowBlock()) } }
        Design.ContextMenuItem { text: "放回聊天"; iconName: "back"; visible: !header.detached && header.viewState.placement === BlockViewRegistry.Windowed; onTriggered: header.controller.blockViews.reattach(header.block.blockId) }
        Design.ContextMenuItem { text: "导出内容数据…"; iconName: "download"; onTriggered: header.controller.requestBlockExport(header.windowBlock()) }
        MenuSeparator { }
        Design.ContextMenuItem { text: "关闭此内容"; iconName: "close"; destructive: true; visible: !header.detached && header.viewState.placement === BlockViewRegistry.Inline; onTriggered: { header.prepareDisclosure(); header.controller.blockViews.closeInline(header.block.blockId) } }
    }
}
