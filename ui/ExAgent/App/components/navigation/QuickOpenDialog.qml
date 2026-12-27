pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
import "JumpTargets.js" as Targets

Design.WorkbenchDialog {
    id: panel
    required property QtObject chat
    required property WorkspaceController workspace
    required property var terminalRows
    required property var terminalTabs
    signal targetChosen(var row)
    property var teamData: ({})
    property bool files: false
    property var targets: []
    property var results: []
    function updateResults(keepFile: bool) {
        if (!visible) return
        const selected = keepFile && list.currentIndex >= 0 ? results[list.currentIndex]?.file : ""
        results = files ? indexer.matches(input.text,workspace.tabs) : Targets.filter(targets,input.text)
        const kept = selected ? results.findIndex(row => row.file === selected) : -1
        list.currentIndex = kept >= 0 ? kept : results.length ? 0 : -1
    }
    function collectTargets() {
        // 展示数据使用独立资源视图；快速跳转只提供正式项目，展示节点不是可打开的工作区。
        return Targets.collect(chat.projects.rows.filter(row => !row.sample && !row.sampleGroup && row.kind !== ProjectNavigator.UnboundRow),chat.agent.workspaceActivity(true),terminalRows,terminalTabs).concat(Targets.collectTeams(teamData)).map(row => Object.assign({},row,{searchType:Design.UiText.get(row.type || "")}))
    }
    function refreshTargets() {
        targets=collectTargets()
        updateResults(false)
    }
    function queryTargets(query) {
        // 与快速跳转使用同一套排序，审批凭据不作为搜索结果返回。
        return Targets.filter(collectTargets(),query).map(row=>{
            const item=Object.assign({},row)
            delete item.token
            return item
        })
    }
    function begin(fileMode: bool) {
        files=fileMode
        input.clear()
        open()
        if (files) indexer.scan(workspace.writableWorkspace ? workspace.rootPath : "")
        else refreshTargets()
        // 点击事件和弹出过渡结束后再定位，避免导航按钮或弹层接管焦点。
        Qt.callLater(panel.focusInput)
    }
    function focusInput() { if (panel.visible) input.forceActiveFocus(Qt.ShortcutFocusReason) }
    function selectCurrent() {
        if (list.currentIndex >= 0 && list.currentIndex < results.length) targetChosen(results[list.currentIndex])
    }
    function move(step: int) {
        list.currentIndex=Math.max(0,Math.min(results.length-1,list.currentIndex+step))
        list.positionViewAtIndex(list.currentIndex,ListView.Contain)
    }
    QuickFileIndex { id: indexer; onChanged: if (panel.files) panel.updateResults(true) }
    onClosed: { indexer.scan(""); targets=[]; results=[] }
    onOpened: Qt.callLater(panel.focusInput)
    focus: true
    parent: Overlay.overlay; modal: true; anchors.centerIn: Overlay.overlay
    sizeClass: Design.WorkbenchDialog.Wide
    preferredHeight: 460
    title: Design.UiText.get(files ? "快速打开文件" : "快速跳转项目资源")
    contentItem: ColumnLayout {
        spacing: 8
        RowLayout {
            Design.DialogInput {
                id: input; Layout.fillWidth: true
                placeholderText: Design.UiText.get(panel.files ? "搜索当前工作树的文件名或路径" : "搜索项目、工作树、会话、团队、成员或终端")
                onTextChanged: panel.updateResults(false)
                Keys.onDownPressed: panel.move(1)
                Keys.onUpPressed: panel.move(-1)
                onAccepted: panel.selectCurrent()
            }
            Design.DialogAction { text: Design.UiText.get(panel.files ? "切换工作树" : "查找文件"); onClicked: panel.begin(!panel.files) }
        }
        ListView {
            id: list; Layout.fillHeight: true; Layout.fillWidth: true
            clip: true; reuseItems: true; model: panel.results
            ScrollBar.vertical: ScrollBar {}
            delegate: ItemDelegate {
                id: row
                required property var modelData
                required property int index
                width: list.width
                // 项目名与副标题相同时只显示和朗读一次，路径不同的工作树仍保留完整说明。
                readonly property string detail: modelData.detail && modelData.detail !== modelData.title ? modelData.detail : ""
                Accessible.name: modelData.title + (detail ? " " + detail : "")
                verticalPadding: 8
                horizontalPadding: 12
                background: Rectangle { radius: Design.Theme.controlRadius; color: row.index === list.currentIndex ? Design.Theme.selected : row.hovered ? Design.Theme.hover : "transparent" }
                contentItem: RowLayout {
                    spacing: 12
                    ColumnLayout {
                        spacing: 2; Layout.fillWidth: true; Layout.minimumWidth: 0
                        Design.InterfaceLabel { text: row.modelData.title; textFormat: Text.PlainText; elide: Text.ElideRight; Layout.fillWidth: true }
                        Design.InterfaceLabel { visible: !!row.detail; text: row.detail; textFormat: Text.PlainText; elide: Text.ElideMiddle; Layout.fillWidth: true; font.pixelSize: Design.Theme.captionSize; color: Design.Theme.secondary }
                    }
                    Design.InterfaceLabel { text: Design.UiText.get(row.modelData.type || "文件"); font.pixelSize: Design.Theme.captionSize; color: row.modelData.pending ? Design.Theme.warning : Design.Theme.secondary }
                }
                onClicked: panel.targetChosen(modelData)
            }
            Label { anchors.centerIn: parent; visible: !list.count
                text: Design.UiText.get(panel.files && indexer.loading ? "正在索引文件…" : panel.files && !panel.workspace.writableWorkspace ? "请先打开工作树" : "没有匹配结果"); color: Design.Theme.secondary }
        }
        Label { visible: panel.files && indexer.limited; text: Design.UiText.get("当前索引达到十万项上限"); color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize }
    }
}
