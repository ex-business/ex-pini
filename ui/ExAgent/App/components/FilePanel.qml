pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import QtCore as Core
import ExAgent.Chat
import ExAgent.App as Design

Rectangle {
    id: root
    function openChanges() { gitDialog.open(); return {requested:true} }
    function readChanges() {
        if (!gitDialog.visible || changes.cliModel.folder !== changes.gitFolder)
            return {failure:"请先打开工作区变更。"}
        const model = changes.cliModel
        return {branch:model.branch,scope:model.scope,selection:model.selection,
                entries:model.entries.slice(0,100),message:model.message}
    }
    required property WorkspaceController workspace
    required property QtObject controller
    // 未绑定目录时只保留引导，避免展示不可用的文件操作。
    FolderDialog {
        id: openDirectory
        title: Design.UiText.get("打开目录")
        onAccepted: root.controller.projects.bindWorkspace(root.controller.currentProjectId, selectedFolder)
    }
    function chooseWorkspace() {
        if (!controller.currentProjectId || !controller.projects.writable || controller.previewMode) return
        openDirectory.open()
    }
    property string locatedPath: ""
    property bool renderedMarkdown: true
    Core.Settings {
        id: layoutPreferences
        category: "file-browser-layout"
        property var horizontalState
        property var verticalState
        property bool expanded: true
    }
    property bool directoryExpanded: layoutPreferences.expanded
    property bool directoryVisible: directoryExpanded
    function toggleDirectory() {
        directoryEntrance.stop(); files.entryOffset = 0
        directoryFade.stop()
        directoryExpanded = !directoryExpanded
        layoutPreferences.expanded = directoryExpanded
        if (!Design.Theme.motionEnabled) { directoryVisible = directoryExpanded; files.opacity = 1; return }
        if (directoryExpanded && !directoryVisible) { directoryVisible = true; files.opacity = 0 }
        directoryFade.to = directoryExpanded ? 1 : 0
        directoryFade.start()
    }
    NumberAnimation {
        id: directoryFade; target: files; property: "opacity"
        duration: Design.Theme.disclosureDuration; easing.type: Easing.OutCubic
        onFinished: { root.directoryVisible = root.directoryExpanded; files.opacity = 1 }
    }
    ParallelAnimation {
        id: directoryEntrance
        NumberAnimation { target: files; property: "entryOffset"; to: 0; duration: Design.Theme.disclosureDuration; easing.type: Easing.OutCubic }
        NumberAnimation { target: files; property: "opacity"; to: 1; duration: Design.Theme.disclosureDuration; easing.type: Easing.OutCubic }
    }
    readonly property bool hasPreview: !!workspace.activePath
    readonly property bool horizontalPreview: width >= 760
    property string browsingRoot: ""
    property string directoryPath: ""
    property var directoryItems: []
    property var directoryHistory: [""]
    property int historyIndex: 0
    property var directoryPositions: ({})
    function rememberDirectory() {
        directoryPositions[directoryPath] = {filter: filter.text, y: files.contentY}
    }
    function travelDirectory(step) {
        const next = historyIndex + step
        if (next < 0 || next >= directoryHistory.length) return
        rememberDirectory(); historyIndex = next
        directoryExpanded = true; directoryVisible = true
        browseDirectory(directoryHistory[next])
    }
    readonly property bool showingFilePath: hasPreview && directoryPath === workspace.activePath.split("/").slice(0,-1).join("/")
    readonly property var breadcrumbSegments: showingFilePath ? workspace.activePath.split("/") : directoryPath ? directoryPath.split("/") : []
    readonly property int matchingCount: directoryItems.filter(item => !filter.text || item.name.toLowerCase().includes(filter.text.toLowerCase())).length
    // 浏览位置独立于工作区根和编辑页签，进入目录不修改目录树展开状态。
    function navigateDirectory(path) {
        rememberDirectory()
        if (path !== directoryPath) {
            directoryHistory = directoryHistory.slice(0, historyIndex + 1).concat([path])
            historyIndex = directoryHistory.length - 1
        }
        directoryExpanded = true; directoryVisible = true
        browseDirectory(path)
    }
    function browseDirectory(path) {
        directoryFade.stop(); directoryVisible = directoryExpanded || !hasPreview
        const previous = directoryPath
        const changed = previous !== path
        directoryEntrance.stop()
        files.entryOffset = 0; files.opacity = 1
        directoryPath = path
        directoryItems = workspace.directoryEntries(path)
        const saved = directoryPositions[path]
        filter.text = saved ? saved.filter : ""
        files.forceLayout(); files.contentY = saved ? Math.max(0, Math.min(saved.y, Math.max(0,files.contentHeight-files.height))) : 0
        // 仅新目录内容做短距离入场，不缓存旧截图，连续反向时直接中断重启。
        if (changed && directoryVisible && Design.Theme.motionEnabled) {
            files.entryOffset = path.length > previous.length ? 12 : -12
            files.opacity = 0.5; directoryEntrance.restart()
        }
    }
    function locateCurrent() {
        navigateDirectory(workspace.activePath.split("/").slice(0,-1).join("/"))
        filter.clear()
        locatedPath = workspace.activePath
        const row = directoryItems.findIndex(item => item.path === locatedPath)
        if (row >= 0) { files.currentIndex = row; files.forceLayout(); files.positionViewAtIndex(row, ListView.Contain) }
    }
    Component.onCompleted: { browsingRoot = workspace.rootPath; browseDirectory("") }
    color: Design.Theme.background
    Connections {
        target: root.workspace
        function onFileActivated() { root.locatedPath = root.workspace.activePath; if (!root.hasPreview) { directoryFade.stop(); root.directoryExpanded = true; root.directoryVisible = true; files.opacity = 1 } }
        function onFilesChanged() { const changed = root.browsingRoot !== root.workspace.rootPath
            if (changed) { root.directoryHistory = [""]; root.historyIndex = 0; root.directoryPositions = ({}) }
            else root.rememberDirectory()
            root.browsingRoot = root.workspace.rootPath; root.browseDirectory(changed ? "" : root.directoryPath) }
    }
    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        RowLayout {
            Layout.fillWidth: true
            visible: !!root.workspace.rootPath
            Layout.margins: 9
            spacing: 5
            Design.FileBreadcrumbs {
                Layout.fillWidth: true
                parts: [root.workspace.rootPath.split("/").pop() || Design.UiText.get("工作区")].concat(root.breadcrumbSegments)
                hasFile: root.showingFilePath
                onDirectoryRequested: (index, anchor) => {
                    if (root.showingFilePath && index === root.breadcrumbSegments.length) root.locateCurrent()
                    else root.navigateDirectory(root.breadcrumbSegments.slice(0,index).join("/"))
                }
            }
            Design.IconButton { iconName: "sidebar"; tooltip: Design.UiText.get(root.directoryExpanded ? "收起目录" : "展开目录"); enabled: root.hasPreview; onClicked: root.toggleDirectory() }
            Design.IconButton { iconName: "back"; tooltip: Design.UiText.get("返回浏览位置"); enabled: root.historyIndex > 0; onClicked: root.travelDirectory(-1) }
            Design.IconButton { iconName: "forward"; tooltip: Design.UiText.get("前进浏览位置"); enabled: root.historyIndex + 1 < root.directoryHistory.length; onClicked: root.travelDirectory(1) }
            Design.IconButton { iconName: "arrow"; tooltip: Design.UiText.get("上一级目录"); enabled: !!root.directoryPath; onClicked: root.navigateDirectory(root.directoryPath.split("/").slice(0,-1).join("/")) }
            Design.IconButton { iconName: "locate"; tooltip: Design.UiText.get("定位当前文件"); enabled: root.hasPreview; onClicked: root.locateCurrent() }
            Design.IconButton { iconName: "branch"; tooltip: Design.UiText.get("工作区变更"); enabled: !!root.workspace.rootPath; onClicked: gitDialog.open() }
            Design.IconButton { id: editorMenuButton; visible: root.hasPreview && !!root.workspace.document && root.workspace.document.editable && !!filePreview.currentPlugin && filePreview.currentPlugin.codeActionsAvailable === true; iconName: "dots"; tooltip: Design.UiText.get("编辑器操作"); onClicked: filePreview.showCodeActions(editorMenuButton) }
            Design.IconButton { visible: root.hasPreview && root.workspace.viewer.sourceToggle===true; iconName: "code"; tooltip: Design.UiText.get("切换源码和预览"); onClicked: filePreview.togglePreview() }
        }
        // 当前文件已在可点击路径中突出显示，不再占一行重复文件名。
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
        RowLayout {
            visible: root.directoryVisible && !!root.workspace.rootPath
            Layout.fillWidth: true; Layout.margins: 9
            TextField {
                id: filter
                Layout.fillWidth: true; implicitHeight: 28
                placeholderText: Design.UiText.get("筛选当前目录…"); font.pixelSize: 12; color: Design.Theme.text
                leftPadding: 28
                background: Rectangle { radius: Design.Theme.controlRadius; color: Design.Theme.background; border.color: Design.Theme.border; Design.Icon { x: 10; anchors.verticalCenter: parent.verticalCenter; name: "search"; width: 13; height: 13 } }
            }
            Design.IconButton { visible: !!filter.text; iconName: "close"; tooltip: Design.UiText.get("清空筛选"); onClicked: filter.clear() }
            Design.IconButton { iconName: "refresh"; tooltip: "刷新文件列表"; onClicked: root.workspace.refresh() }
        }
        Text {
            visible: !!root.workspace.rootPath && root.directoryVisible && root.matchingCount === 0
            Layout.fillWidth: true; Layout.margins: 16; wrapMode: Text.Wrap
            text: Design.UiText.get(filter.text ? "没有匹配项，可清空筛选或进入其他目录。" : "当前目录没有可显示的文件。")
            color: Design.Theme.secondary; font.pixelSize: 12
        }
        Text { visible: root.workspace.error.length > 0; Layout.fillWidth: true; Layout.margins: 12; text: Design.UiText.get(root.workspace.error); textFormat: Text.PlainText; wrapMode: Text.Wrap; color: Design.Theme.warning; font.pixelSize: 12 }
        ColumnLayout {
            visible: !root.workspace.rootPath
            Layout.fillWidth: true; Layout.fillHeight: true
            spacing: 12
            Item { Layout.fillHeight: true }
            Label { Layout.alignment: Qt.AlignHCenter; text: Design.UiText.get("尚未打开工作区"); color: Design.Theme.text }
            Label { Layout.fillWidth: true; Layout.margins: 20; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; text: Design.UiText.get(root.controller.currentProjectId ? "打开本地目录，浏览文件并查看代码。" : "请先选择项目中的会话，再打开本地目录。"); color: Design.Theme.secondary }
            Design.DialogAction { Layout.alignment: Qt.AlignHCenter; text: Design.UiText.get("打开目录"); enabled: !!root.controller.currentProjectId && root.controller.projects.writable && !root.controller.previewMode; onClicked: root.chooseWorkspace() }
            Item { Layout.fillHeight: true }
        }
        // 窄栏上下排列，宽栏左右排列；打开文件始终保留目录树。
        SplitView {
            handle: Design.ConversationReadingArea.Divider {}
            id: directorySplit
            visible: !!root.workspace.rootPath
            function restoreLayout() {
                const saved = root.horizontalPreview ? layoutPreferences.horizontalState : layoutPreferences.verticalState
                if (saved) restoreState(saved)
            }
            Component.onCompleted: Qt.callLater(restoreLayout)
            onOrientationChanged: Qt.callLater(restoreLayout)
            onResizingChanged: if (!resizing) {
                if (root.horizontalPreview) layoutPreferences.horizontalState = saveState()
                else layoutPreferences.verticalState = saveState()
            }
            Layout.fillWidth: true; Layout.fillHeight: true
            clip: true
            orientation: root.horizontalPreview ? Qt.Horizontal : Qt.Vertical
        ListView {
            id: files
            visible: root.directoryVisible || !root.hasPreview
            enabled: root.directoryExpanded || !root.hasPreview
            property real entryOffset: 0
            transform: Translate { x: files.entryOffset }
            SplitView.fillWidth: !root.hasPreview
            SplitView.fillHeight: !root.hasPreview || root.horizontalPreview
            SplitView.preferredWidth: 220; SplitView.minimumWidth: 120
            SplitView.preferredHeight: root.hasPreview ? 180 : 400; SplitView.minimumHeight: 90
            clip: true; reuseItems: true
            model: root.directoryItems
            ScrollBar.vertical: ScrollBar { width: 5 }
            delegate: Button {
                id: entry
                HoverHandler { cursorShape: Qt.PointingHandCursor }
                required property var modelData
                width: files.width
                height: filter.text.length === 0 || modelData.name.toLowerCase().includes(filter.text.toLowerCase()) ? 32 : 0
                visible: height > 0
                leftPadding: 10
                Accessible.name: (modelData.directory ? "文件夹 " : "预览文件 ") + modelData.path
                onClicked: {
                    if (modelData.directory) root.navigateDirectory(modelData.path)
                    else root.workspace.previewWorkspaceFile(modelData.path)
                }
                onDoubleClicked: if (!modelData.directory) { root.workspace.openWorkspaceFile(modelData.path); root.workspace.pinTab(root.workspace.activeTab) }
                background: Rectangle {
                    radius: Design.Theme.controlRadius
                    Design.HoverTint on color {}
                    color: entry.modelData.path === root.locatedPath || entry.modelData.path === root.workspace.activePath
                        ? Design.Theme.selected : entry.hovered ? Design.Theme.hover : Qt.alpha(Design.Theme.hover, 0)
                }
                contentItem: RowLayout {
                    spacing: 6
                    Design.Icon { name: entry.modelData.directory ? entry.modelData.expanded ? "down" : "right" : "file"; implicitWidth: 16; implicitHeight: 16 }
                    Text { text: entry.modelData.name; textFormat: Text.PlainText; Layout.fillWidth: true; elide: Text.ElideMiddle; font.pixelSize: 13; color: Design.Theme.text }
                    Item {
                        // 槽位固定，隐藏的差异按钮不拦截文件点击。
                        visible: !entry.modelData.directory
                        implicitWidth: 32; implicitHeight: 32
                        HoverHandler { id: slotHover }
                        Design.IconButton {
                            anchors.fill: parent
                            visible: entry.hovered || slotHover.hovered || entry.activeFocus || activeFocus || root.locatedPath === entry.modelData.path
                            iconSize: 16
                            iconName: "branch"; tooltip: Design.UiText.get("查看文件差异")
                            onClicked: {
                                gitDialog.open()
                                changes.showPath(entry.modelData.path)
                            }
                        }
                    }
                }
            }
        }
        Design.FilePreview { id: filePreview; visible: root.hasPreview; SplitView.fillWidth: true; SplitView.fillHeight: true; SplitView.minimumWidth: 220; SplitView.minimumHeight: 160; workspace: root.workspace; controller: root.controller; renderedMarkdown: root.renderedMarkdown }
        }
    }
    Design.WorkbenchDialog {
        id: gitDialog
        title: "工作区变更"; sizeClass: Design.WorkbenchDialog.Tool
        parent: Overlay.overlay; anchors.centerIn: Overlay.overlay; modal: true
        standardButtons: Dialog.Close
        contentItem: Design.WorkspaceGitChanges {
            id: changes
            chat: root.controller
            writable: root.workspace.writableWorkspace
            folder: root.workspace.rootPath
            implicitHeight: Math.min(560, gitDialog.maximumBodyHeight)
            onOpenRequested: path => { root.workspace.openWorkspaceFile(path); gitDialog.close() }
            onRevealRequested: path => {
                root.navigateDirectory(path.split("/").slice(0,-1).join("/"))
                filter.clear()
                root.locatedPath = path
                files.forceActiveFocus(); gitDialog.close()
            }
        }

    }
}
