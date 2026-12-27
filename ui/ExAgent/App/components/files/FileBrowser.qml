import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

import QtCore as Core

// 所有入口共用一个浏览器。来源只提供已授权的目录、预览及可用操作。
Item {
    id: shell
    property string title
    property bool viewing: true
    property bool hasDirectory: true
    property bool closable: true
    property bool canLocate: false
    property bool sourceToggle: false
    property Component modeSelector: null
    property bool refreshable: false
    property string errorText
    property alias heading: caption.data
    property alias navigation: navigationTools.data
    property alias actions: extraTools.data
    property alias preview: pane.data
    property alias list: files
    property alias filter: field
    property alias model: files.model
    property alias delegate: files.delegate
    property alias listHeader: files.header
    property alias listFooter: files.footer
    signal closeRequested()
    signal locateRequested()
    signal refreshRequested()
    signal toggleSourceRequested()
    readonly property bool wide: split.orientation === Qt.Horizontal
    // 嵌入节点的短面板放不下目录和正文时，只展示一侧，不改写正常窗口的分栏偏好。
    readonly property bool singlePane: hasDirectory && !wide && height < 340
    property bool directoryOnly: false
    onSinglePaneChanged: directoryOnly = false
    readonly property bool showTree: hasDirectory && (!viewing || (singlePane ? directoryOnly : expanded))
    property bool expanded: preferences.expanded
    function showDirectory() {
        if (singlePane) directoryOnly = true
        else expanded = true
    }
    function showContent() { directoryOnly = false }
    // 横竖方向分别记忆用户拖动结果，避免窄窗高度覆盖宽窗宽度。
    Core.Settings {
        id: preferences
        category: "file-browser-layout"
        property var horizontalState
        property var verticalState
        property bool expanded: true
    }
    component Filter: TextField {
        implicitHeight: 28
        placeholderText: Design.UiText.get("筛选当前目录…")
        font.pixelSize: Design.Theme.captionSize
        color: Design.Theme.text
        leftPadding: 28
        background: Rectangle {
            radius: Design.Theme.controlRadius
            color: Design.Theme.background
            border.color: Design.Theme.border
            Design.Icon { x: 10; anchors.verticalCenter: parent.verticalCenter; name: "search"; width: 13; height: 13 }
        }
    }
    component Entry: Button {
        id: row
        property bool folder: false
        property bool opened: false
        property bool nested: false
        property bool selected: false
        property string glyph: "file"
        property alias actions: trailing.data
        implicitHeight: 32
        leftPadding: nested ? 26 : 10
        rightPadding: 6
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        ToolTip.visible: hovered && title.truncated
        ToolTip.delay: 450
        ToolTip.text: text.replace(/&/g,"&amp;").replace(/</g,"&lt;")
        background: Rectangle {
            radius: Design.Theme.controlRadius
            Design.HoverTint on color {}
            color: row.selected ? Design.Theme.selected : row.hovered ? Design.Theme.hover : Qt.alpha(Design.Theme.hover,0)
        }
        contentItem: RowLayout {
            spacing: 6
            Design.Icon { visible: row.folder; name: row.opened ? "down" : "right"; implicitWidth: 13; implicitHeight: 13 }
            Design.Icon { name: row.folder ? "folder" : row.glyph; implicitWidth: 16; implicitHeight: 16 }
            Text {
                id: title
                text: row.text; textFormat: Text.PlainText
                Layout.fillWidth: true; Layout.minimumWidth: 0
                elide: Text.ElideMiddle; font.pixelSize: Design.Theme.bodySize; color: Design.Theme.text
            }
            RowLayout { id: trailing; spacing: 0; visible: children.length > 0 }
        }
    }
    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        GridLayout {
            id: bar
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.margins: 8
            readonly property bool compact: width < tools.implicitWidth + (shell.closable ? closeButton.implicitWidth : 0) + 150
            columns: compact ? 2 : 3
            columnSpacing: 4
            rowSpacing: 2
            RowLayout {
                id: caption
                Layout.row: 0; Layout.column: 0
                Layout.fillWidth: true; Layout.minimumWidth: 0
                Label {
                    visible: !!shell.title
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    text: shell.title; textFormat: Text.PlainText
                    elide: Text.ElideMiddle; color: Design.Theme.text
                    font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium
                }
            }
            RowLayout {
                id: tools
                Layout.row: bar.compact ? 1 : 0
                Layout.column: bar.compact ? 0 : 1
                Layout.columnSpan: bar.compact ? 2 : 1
                // 空扩展槽不能拉伸图标间距，面板变宽时只增加路径可用空间。
                Layout.fillWidth: false
                Layout.maximumWidth: implicitWidth
                Layout.alignment: Qt.AlignRight
                spacing: 2
                Design.IconButton {
                    visible: shell.hasDirectory
                    enabled: shell.viewing
                    iconName: "sidebar"
                    tooltip: Design.UiText.get(shell.showTree ? "收起目录" : "展开目录")
                    onClicked: {
                        if (shell.singlePane) {
                            shell.directoryOnly = !shell.directoryOnly
                            return
                        }
                        shell.expanded = !shell.expanded
                        preferences.expanded = shell.expanded
                    }
                }
                RowLayout { id: navigationTools; spacing: 2; Layout.fillWidth: false; visible: children.length > 0 }
                Design.IconButton {
                    visible: shell.hasDirectory
                    enabled: shell.canLocate
                    iconName: "locate"; tooltip: Design.UiText.get("定位当前文件")
                    onClicked: { shell.showDirectory(); shell.locateRequested() }
                }
                RowLayout { id: extraTools; spacing: 2; Layout.fillWidth: false; visible: children.length > 0 }
                // 插件提供完整模式菜单时收起通用二态按钮，避免重复操作。
                Loader {
                    visible: pane.visible && !!item
                    sourceComponent: shell.modeSelector
                    Layout.fillWidth: false
                }
                Design.IconButton {
                    visible: pane.visible && shell.sourceToggle && !shell.modeSelector
                    iconName: "code"; tooltip: Design.UiText.get("切换源码和预览")
                    onClicked: shell.toggleSourceRequested()
                }
            }
            Design.IconButton {
                id: closeButton
                Layout.row: 0; Layout.column: bar.compact ? 1 : 2
                visible: shell.closable
                iconName: "close"; tooltip: Design.UiText.get("关闭文件面板")
                onClicked: shell.closeRequested()
            }
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
        Label {
            Layout.fillWidth: true; Layout.margins: 8
            visible: !!text; text: shell.errorText; textFormat: Text.PlainText
            wrapMode: Text.Wrap; color: Design.Theme.warning; font.pixelSize: Design.Theme.captionSize
        }
        Design.ConversationReadingArea.PaneSplit {
            id: split
            Layout.fillWidth: true; Layout.fillHeight: true
            Layout.minimumWidth: 0; Layout.minimumHeight: 0
            clip: true
            function restoreLayout() {
                const saved = shell.wide ? preferences.horizontalState : preferences.verticalState
                if (saved) restoreState(saved)
            }
            Component.onCompleted: Qt.callLater(restoreLayout)
            onOrientationChanged: Qt.callLater(restoreLayout)
            onResizingChanged: if (!resizing && shell.showTree && shell.viewing) {
                if (shell.wide) preferences.horizontalState = saveState()
                else preferences.verticalState = saveState()
            }
            ColumnLayout {
                visible: shell.showTree
                // 仅目录淡入，正文不重建，避免切换时闪白或重复排版。
                onVisibleChanged: {
                    reveal.stop()
                    if (visible && shell.viewing && Design.Theme.motionEnabled) reveal.start()
                    else opacity = 1
                }
                NumberAnimation on opacity {
                    id: reveal
                    running: false
                    from: 0.55; to: 1
                    duration: Design.Theme.disclosureDuration
                    easing.type: Easing.OutCubic
                }
                SplitView.fillWidth: !shell.viewing
                SplitView.fillHeight: !shell.viewing || shell.wide || shell.singlePane
                SplitView.preferredWidth: 220; SplitView.minimumWidth: 140
                SplitView.preferredHeight: 180; SplitView.minimumHeight: 90
                spacing: 0
                RowLayout {
                    Layout.fillWidth: true; Layout.margins: 8
                    spacing: 2
                    Filter { id: field; Layout.fillWidth: true; Layout.minimumWidth: 0 }
                    Design.IconButton { visible: !!field.text; iconName: "close"; tooltip: Design.UiText.get("清空筛选"); onClicked: field.clear() }
                    Design.IconButton { visible: shell.refreshable; iconName: "refresh"; tooltip: Design.UiText.get("刷新文件列表"); onClicked: shell.refreshRequested() }
                }
                ListView {
                    id: files
                    Layout.fillWidth: true; Layout.fillHeight: true
                    Layout.minimumWidth: 0; Layout.minimumHeight: 0
                    property real entryOffset: 0
                    transform: Translate { x: files.entryOffset }
                    clip: true; reuseItems: true
                    ScrollBar.vertical: ScrollBar { width: 5 }
                }
            }
            Item {
                id: pane
                visible: shell.viewing && !(shell.singlePane && shell.showTree)
                SplitView.fillWidth: true; SplitView.fillHeight: true
                SplitView.minimumWidth: shell.wide ? 220 : 0
                SplitView.minimumHeight: Math.min(160, split.height * 0.5)
                clip: true
            }
        }
    }
}
