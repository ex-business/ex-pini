pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import ExAgent.Chat
import ExAgent.App as Design

Rectangle {
    id: root
    signal closeRequested()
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
    readonly property var files: browser.list
    readonly property var filter: browser.filter
    ParallelAnimation {
        id: directoryEntrance
        NumberAnimation { target: root.files; property: "entryOffset"; to: 0; duration: Design.Theme.disclosureDuration; easing.type: Easing.OutCubic }
        NumberAnimation { target: root.files; property: "opacity"; to: 1; duration: Design.Theme.disclosureDuration; easing.type: Easing.OutCubic }
    }
    readonly property bool hasPreview: !!workspace.activePath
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
        browser.showDirectory()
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
        browser.showDirectory()
        browseDirectory(path)
    }
    function browseDirectory(path) {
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
        if (changed && browser.showTree && Design.Theme.motionEnabled) {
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
        function onFileActivated() { root.locatedPath = root.workspace.activePath; if (!root.hasPreview) { browser.showDirectory(); files.opacity = 1 } }
        function onFilesChanged() { const changed = root.browsingRoot !== root.workspace.rootPath
            if (changed) { root.directoryHistory = [""]; root.historyIndex = 0; root.directoryPositions = ({}) }
            else root.rememberDirectory()
            root.browsingRoot = root.workspace.rootPath; root.browseDirectory(changed ? "" : root.directoryPath) }
    }
    Design.FileBrowser {
        id: browser
        anchors.fill: parent
        hasDirectory: !!root.workspace.rootPath
        viewing: root.hasPreview || !hasDirectory
        title: hasDirectory ? "" : Design.UiText.get("工作区")
        refreshable: true
        canLocate: root.hasPreview
        modeSelector: root.hasPreview ? filePreview.modeSelector : null
        sourceToggle: root.hasPreview && root.workspace.viewer.sourceToggle === true
        errorText: root.workspace.error ? Design.UiText.get(root.workspace.error) : ""
        onRefreshRequested: root.workspace.refresh()
        onLocateRequested: root.locateCurrent()
        onToggleSourceRequested: filePreview.togglePreview()
        onCloseRequested: root.closeRequested()
        heading: Design.FileBreadcrumbs {
            Layout.minimumWidth: 0
            visible: !!root.workspace.rootPath
            Layout.fillWidth: true
            parts: [root.workspace.rootPath.split("/").pop() || Design.UiText.get("工作区")].concat(root.breadcrumbSegments)
            hasFile: root.showingFilePath
            onDirectoryRequested: (index, anchor) => {
                if (root.showingFilePath && index === root.breadcrumbSegments.length) root.locateCurrent()
                else root.navigateDirectory(root.breadcrumbSegments.slice(0,index).join("/"))
            }
        }
        navigation: RowLayout {
            visible: browser.hasDirectory
            spacing: 2
            Design.IconButton { iconName: "back"; tooltip: Design.UiText.get("返回浏览位置"); enabled: root.historyIndex > 0; onClicked: root.travelDirectory(-1) }
            Design.IconButton { iconName: "forward"; tooltip: Design.UiText.get("前进浏览位置"); enabled: root.historyIndex + 1 < root.directoryHistory.length; onClicked: root.travelDirectory(1) }
            Design.IconButton { iconName: "arrow"; tooltip: Design.UiText.get("上一级目录"); enabled: !!root.directoryPath; onClicked: root.navigateDirectory(root.directoryPath.split("/").slice(0,-1).join("/")) }
        }
        actions: RowLayout {
            visible: browser.hasDirectory
            spacing: 2
            Design.IconButton { iconName: "branch"; tooltip: Design.UiText.get("工作区变更"); enabled: !!root.workspace.rootPath; onClicked: gitDialog.open() }
            Design.IconButton { id: editorMenuButton; visible: root.hasPreview && !!root.workspace.document && root.workspace.document.editable && !!filePreview.currentPlugin && filePreview.currentPlugin.codeActionsAvailable === true; iconName: "dots"; tooltip: Design.UiText.get("编辑器操作"); onClicked: filePreview.showCodeActions(editorMenuButton) }
        }
        model: root.directoryItems
        listFooter: Text {
            width: root.files.width
            visible: root.matchingCount === 0
            height: visible ? implicitHeight : 0
            padding: 8; wrapMode: Text.Wrap
            text: Design.UiText.get(root.filter.text ? "没有匹配项，可清空筛选或进入其他目录。" : "当前目录没有可显示的文件。")
            color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize
        }
        delegate: Design.FileBrowser.Entry {
            id: entry
            required property var modelData
            width: root.files.width
            height: !root.filter.text || modelData.name.toLowerCase().includes(root.filter.text.toLowerCase()) ? 32 : 0
            visible: height > 0
            folder: modelData.directory
            opened: !!modelData.expanded
            selected: modelData.path === root.locatedPath || modelData.path === root.workspace.activePath
            text: modelData.name
            glyph: /\.(png|jpe?g|webp|svg|gif|bmp|heic|heif)$/i.test(text) ? "image" : "file"
            Accessible.name: (folder ? "文件夹 " : "预览文件 ") + modelData.path
            onClicked: {
                if (folder) root.navigateDirectory(modelData.path)
                else { root.workspace.previewWorkspaceFile(modelData.path); browser.showContent() }
            }
            onDoubleClicked: if (!folder) { root.workspace.openWorkspaceFile(modelData.path); root.workspace.pinTab(root.workspace.activeTab) }
            actions: Item {
                // 差异入口只属于可操作的工作区，成果清单不会继承它。
                visible: !entry.folder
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
        preview: Item {
            anchors.fill: parent
            Design.FilePreview {
                id: filePreview
                anchors.fill: parent
                visible: root.hasPreview
                workspace: root.workspace
                controller: root.controller
                renderedMarkdown: root.renderedMarkdown
            }
            ColumnLayout {
                visible: !root.workspace.rootPath
                anchors.fill: parent
                spacing: 12
                Item { Layout.fillHeight: true }
                Label { Layout.alignment: Qt.AlignHCenter; text: Design.UiText.get("尚未打开工作区"); color: Design.Theme.text }
                Label { Layout.fillWidth: true; Layout.margins: 20; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; text: Design.UiText.get(root.controller.currentProjectId ? "打开本地目录，浏览文件并查看代码。" : "请先选择项目中的会话，再打开本地目录。"); color: Design.Theme.secondary }
                Design.DialogAction { Layout.alignment: Qt.AlignHCenter; text: Design.UiText.get("打开目录"); enabled: !!root.controller.currentProjectId && root.controller.projects.writable && !root.controller.previewMode; onClicked: root.chooseWorkspace() }
                Item { Layout.fillHeight: true }
            }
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
