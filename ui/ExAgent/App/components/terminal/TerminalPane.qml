pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

Rectangle {
    id: root
    required property string terminalId
    required property var backend
    property string caption: ""
    readonly property bool supported: surface.supported
    function focusTerminal() { surface.forceActiveFocus() }
    color: Design.Theme.terminalTokens.code; radius: Design.Theme.messageRadius
    border.color: Design.Theme.terminalTokens.border
    ColumnLayout {
        anchors.fill: parent; anchors.margins: 1; spacing: 0
        RowLayout {
            Layout.leftMargin: 11; Layout.rightMargin: 6; Layout.fillWidth: true; Layout.preferredHeight: 32
            Design.Icon { name: "terminal"; color: Design.Theme.terminalTokens.secondary; implicitWidth: 16; implicitHeight: 16 }
            Text { text: root.caption; color: Design.Theme.terminalTokens.text; font.pixelSize: Design.Theme.captionSize; Layout.fillWidth: true; elide: Text.ElideMiddle }
            Design.IconButton { iconName: "dots"; tooltip: "终端工具"; iconColor: Design.Theme.terminalTokens.secondary; implicitWidth: 32; implicitHeight: 32; onClicked: terminalMenu.popup() }
            Design.IconButton { text: "查找"; tooltip: "查找终端回滚"; iconName: "search"; iconColor: Design.Theme.terminalTokens.secondary; iconSize: 16; implicitWidth: 32; implicitHeight: 32; onClicked: history.open() }
        }
        Rectangle { color: Design.Theme.terminalTokens.border; Layout.fillWidth: true; implicitHeight: 1 }
        TerminalSurface {
            id: surface
            Layout.fillWidth: true; Layout.fillHeight: true; Layout.margins: 8
            fontSize: TerminalPreferences.values.fontSize
            theme: TerminalPreferences.values.theme
            target: root.visible ? root.terminalId : ""
            ToolTip { id: pasteNotice; timeout: 3000 }
            onContextMenuRequested: (x,y) => { actions.x=x; actions.y=y; actions.open() }
            Design.ContextMenu {
                id: actions
                Design.ContextMenuItem { iconName: "copy"; text: "复制选中内容"; onTriggered: surface.copySelection() }
                Design.ContextMenuItem { text: "粘贴"; onTriggered: surface.pasteClipboard() }
                Design.ContextMenuItem { text: "打开链接"; visible: !!surface.contextLink; onTriggered: surface.openLink() }
                Design.ContextMenuItem { iconName: "copy"; text: "复制链接"; visible: !!surface.contextLink; onTriggered: surface.copyLink() }
            }
            onPasteRejected: reason => pasteNotice.show(reason)
        }
        Label { visible: !!surface.error; text: surface.error; color: Design.Theme.terminalTokens.warning; Layout.leftMargin: 8 }
    }
    TerminalSettings { id: settings; parent: Overlay.overlay; onClosed: surface.forceActiveFocus() }
    Design.ContextMenu {
        id: terminalMenu
    Design.ContextMenu {
        id: quickCommands
        title: "快速命令"
        Instantiator {
            model: (TerminalPreferences.values.commands || "").split("\n").filter(line => !!line.trim())
            delegate: Design.ContextMenuItem {
                required property string modelData
                text: modelData
                onTriggered: { surface.insertCommand(modelData); surface.forceActiveFocus() }
            }
            onObjectAdded: (index,item) => quickCommands.insertItem(index,item)
            onObjectRemoved: (index,item) => quickCommands.removeItem(item)
        }
    }
    Design.ContextMenu {
        id: terminalKeys
        title: "原生按键"
        Design.ContextMenuItem { text: "中断 · Ctrl+C"; onTriggered: { surface.sendControl(0); surface.forceActiveFocus() } }
        Design.ContextMenuItem { text: "输入结束 · Ctrl+D"; onTriggered: { surface.sendControl(1); surface.forceActiveFocus() } }
        Design.ContextMenuItem { text: "清屏 · Ctrl+L"; onTriggered: { surface.sendControl(2); surface.forceActiveFocus() } }
        Design.ContextMenuItem { text: "行首 · Ctrl+A"; onTriggered: { surface.sendControl(3); surface.forceActiveFocus() } }
        Design.ContextMenuItem { text: "行尾 · Ctrl+E"; onTriggered: { surface.sendControl(4); surface.forceActiveFocus() } }
    }
        Design.ContextMenuItem { iconName: "settings"; text: "终端设置…"; onTriggered: settings.open() }
    }
    TerminalHistoryDialog { id: history; backend: root.backend; terminalId: root.terminalId; parent: Overlay.overlay }
}
