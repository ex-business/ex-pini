pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 预览读取现有目录，不接入安装、启停或发送动作。关闭卸载示例，保留旁边的会话。
Pane {
    id: root
    required property var service
    signal dismissed()
    signal manageRequested()
    property var entries: []
    property string failure: ""
    padding: 20
    topPadding: 12
    background: Rectangle {
        color: Design.Theme.background
        Rectangle { width: 1; height: parent.height; color: Design.Theme.divider }
    }
    transform: Design.EntranceMotion { id: motion; targetItem: root; horizontal: true }
    opacity: motion.contentOpacity
    Keys.onEscapePressed: event => { event.accepted = true; root.dismissed() }
    // 服务重连时失效的目录不能继续显示为可用。
    onServiceChanged: Qt.callLater(refresh)
    function refresh() {
        if (!service) {
            entries = []
            failure = Design.UiText.get("插件服务暂不可用")
            return
        }
        const reply = service.operate("builtins", {})
        failure = reply.ok ? "" : Design.UiText.error(reply.error)
        const rows = reply.ok ? reply.result.items || [] : []
        if (JSON.stringify(entries) !== JSON.stringify(rows)) entries = rows
    }
    Component.onCompleted: {
        Qt.callLater(refresh)
        catalog.focusSearch()
    }
    Timer {
        running: root.visible && !!root.service && !root.failure
        interval: 1500
        repeat: true
        onTriggered: root.refresh()
    }
    contentItem: ColumnLayout {
        spacing: 14
        RowLayout {
            Layout.fillWidth: true
            visible: !catalog.previewEntry
            spacing: 10
            Design.Icon { name: "plugin"; Layout.preferredWidth: 18; Layout.preferredHeight: 18; color: Design.Theme.text }
            Design.InterfaceLabel {
                Layout.fillWidth: true
                text: Design.UiText.get("插件库")
                font.weight: Font.DemiBold
                font.pixelSize: Design.Theme.pageTitleSize
                color: Design.Theme.text
            }
            Design.DialogAction {
                text: Design.UiText.get("管理插件")
                quiet: true
                onClicked: root.manageRequested()
            }
            Design.IconButton {
                iconName: "close"
                tooltip: Design.UiText.get("关闭")
                onClicked: root.dismissed()
            }
        }
        Rectangle {
            visible: !catalog.previewEntry
            Layout.fillWidth: true
            implicitHeight: 1
            color: Design.Theme.divider
        }
        RowLayout {
            visible: !!root.failure
            Layout.fillWidth: true
            Design.InterfaceLabel {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.failure
                wrapMode: Text.Wrap
                color: Design.Theme.warning
            }
            Design.DialogAction { text: Design.UiText.get("重试"); onClicked: root.refresh() }
        }
        Design.BuiltinPluginsPane {
            id: catalog
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumWidth: 0
            Layout.minimumHeight: 0
            visible: !root.failure
            previewOnly: true
            entries: root.entries
            maximumHeight: root.availableHeight
            onCloseRequested: root.dismissed()
        }
        Item { visible: !!root.failure; Layout.fillHeight: true }
    }
}
