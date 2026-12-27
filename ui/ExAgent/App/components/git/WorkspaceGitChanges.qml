pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

FocusScope {
    id: root
    readonly property alias cliModel: git
    required property QtObject chat
    property bool writable: false
    required property string folder
    readonly property string gitFolder: chat.previewMode ? folder : chat.repositoryPath
    function treePath(path) { return gitFolder !== folder && gitFolder.startsWith(folder + "/") ? gitFolder.slice(folder.length + 1) + "/" + path : path }
    signal revealRequested(string path)
    signal openRequested(string path)
    readonly property string selectedPath: git.selection.slice(git.selection.indexOf(":") + 1)
    readonly property var hunks: {
        const rows = []
        const lines = git.lines
        for (let i = 0; i < lines.length; ++i)
            if (/^@{2,} -/.test(lines[i])) rows.push(i)
        return rows
    }
    property string pathMessage: ""
    property var origin: ({})
    function updateOrigin() {
        origin = visible && git.fileEvidence.signature ? chat.reviewOrigin(git.fileEvidence) : ({})
    }
    Connections {
        target: root.chat
        function onReviewEvidenceChanged() { root.updateOrigin() }
        function onWorkspaceChanged() { root.updateOrigin() }
    }
    property int hunk: -1
    function showPath(path: string) {
        // 文件树以父目录为根，差异列表以任务仓库为根；双向转换避免选错同名文件。
        const prefix = gitFolder !== folder && gitFolder.startsWith(folder + "/") ? gitFolder.slice(folder.length + 1) + "/" : ""
        if (prefix && !path.startsWith(prefix)) { pathMessage = Design.UiText.get("此文件不属于当前任务来源仓库"); return }
        pathMessage = ""
        git.selectFile(prefix ? path.slice(prefix.length) : path)
        patch.forceActiveFocus()
    }
    function jump(direction: int) {
        const count = hunks.length
        if (!count) return
        hunk = hunk < 0 ? (direction > 0 ? 0 : count - 1) : (hunk + direction + count) % count
        patch.positionViewAtIndex(hunks[hunk], ListView.Beginning)
        patch.forceActiveFocus()
    }
    Shortcut { sequence: "F7"; enabled: root.visible && root.activeFocus && root.hunks.length > 0; onActivated: root.jump(1) }
    Shortcut { sequence: "Shift+F7"; enabled: root.visible && root.activeFocus && root.hunks.length > 0; onActivated: root.jump(-1) }
    onHunksChanged: hunk = -1

    Design.DiffReviewDialog { id: review; chat: root.chat }
    GitChanges {
        id: git
        folder: root.visible ? root.gitFolder : ""
        onLinesChanged: root.updateOrigin()
    }
    function translatedMessage(message: string): string {
        const end = message.indexOf("\n")
        return end < 0 ? Design.UiText.get(message) : Design.UiText.get(message.slice(0, end)) + message.slice(end)
    }
    function areaName(area: int): string {
        switch (area) {
        case GitChanges.Compared: return Design.UiText.get("版本差异")
        case GitChanges.Index: return Design.UiText.get("已暂存")
        case GitChanges.Untracked: return Design.UiText.get("未跟踪")
        case GitChanges.Conflict: return Design.UiText.get("冲突")
        default: return Design.UiText.get("未暂存")
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        RowLayout {
            Layout.fillWidth: true
            Layout.margins: 8
            Label {
                Layout.fillWidth: true
                text: Design.UiText.get("%1 项变更").arg(git.entries.length) + (root.gitFolder !== root.folder ? " · " + root.gitFolder.split("/").pop() : "")
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.bold: true
                color: Design.Theme.text
            }
            Design.DialogAction {
                visible: root.chat.reviewNotes.length > 0 && root.chat.workspacePath === root.gitFolder
                text: Design.UiText.get("待发送批注") + " (" + root.chat.reviewNotes.length + ")"
                onClicked: review.begin(false)
            }
            Design.IconButton { iconName: "refresh"; tooltip: Design.UiText.get("刷新变更"); onClicked: git.refresh() }
        }
        Design.DiffScopeBar {
            Layout.fillWidth: true
            Layout.leftMargin: 8; Layout.rightMargin: 8
            folder: root.gitFolder
            changes: git
        }
        Label {
            visible: text.length > 0
            Layout.fillWidth: true
            Layout.leftMargin: 10
            Layout.rightMargin: 10
            text: root.pathMessage || (git.message ? root.translatedMessage(git.message)
                              : git.entries.length === 0 ? Design.UiText.get("工作区没有变更") : "")
            textFormat: Text.PlainText
            wrapMode: Text.WrapAnywhere
            color: Design.Theme.secondary
        }
        ListView {
            id: files
            Layout.fillWidth: true
            Layout.fillHeight: !git.selection
            Layout.preferredHeight: Math.min(contentHeight, root.height * 0.34)
            clip: true
            reuseItems: true
            model: git.entries
            ScrollBar.vertical: ScrollBar {}
            delegate: AbstractButton {
                id: entry
                required property var modelData
                width: files.width
                height: 34
                hoverEnabled: true
                Accessible.name: root.areaName(modelData.area) + " " + modelData.path
                onClicked: { git.select(modelData.key); patch.forceActiveFocus() }
                background: Rectangle {
                    radius: 5
                    color: git.selection === entry.modelData.key ? Design.Theme.selected
                           : entry.hovered ? Design.Theme.hover : "transparent"
                    border.color: entry.visualFocus ? Design.Theme.accent : "transparent"
                }
                contentItem: RowLayout {
                    spacing: 8
                    Label { Layout.leftMargin: 10; text: entry.modelData.code; font.family: Design.Theme.monoFont; color: Design.Theme.secondary }
                    Label {
                        Layout.fillWidth: true
                        text: entry.modelData.path
                        textFormat: Text.PlainText
                        elide: Text.ElideMiddle
                        color: Design.Theme.text
                    }
                    Label { Layout.rightMargin: 4; text: root.areaName(entry.modelData.area); color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize }
                    Design.IconButton {
                        readonly property bool staged: entry.modelData.area === GitChanges.Index
                        visible: actionBar.visible && git.branch.length > 0 && entry.modelData.area !== GitChanges.Conflict
                        enabled: !actionBar.busy
                        iconName: staged ? "minus" : "plus"
                        tooltip: Design.UiText.get(staged ? "撤销暂存" : "暂存文件") + " · " + entry.modelData.path
                        implicitWidth: 32; implicitHeight: 32; iconSize: 16
                        onClicked: actionBar.stageFile(entry.modelData.path, staged)
                    }
                }
            }
        }
        Rectangle { visible: !!git.selection; Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
        RowLayout {
            visible: !!git.selection
            Layout.fillWidth: true
            Layout.leftMargin: 8; Layout.rightMargin: 8
            spacing: 2
            Label {
                Layout.fillWidth: true
                text: root.selectedPath
                textFormat: Text.PlainText
                elide: Text.ElideMiddle
                font.bold: true
                color: Design.Theme.text
            }
            Label {
                visible: root.hunk >= 0
                text: (root.hunk + 1) + "/" + root.hunks.length
                color: Design.Theme.secondary
            }
            Design.IconButton { iconName: "back"; tooltip: Design.UiText.get("上一处差异") + " (Shift+F7)"; enabled: root.hunks.length > 0; onClicked: root.jump(-1) }
            Design.IconButton { iconName: "back"; rotation: 180; tooltip: Design.UiText.get("下一处差异") + " (F7)"; enabled: root.hunks.length > 0; onClicked: root.jump(1) }
            Design.IconButton { iconName: "folder"; tooltip: Design.UiText.get("在文件树中定位"); onClicked: root.revealRequested(root.treePath(root.selectedPath)) }
            Design.IconButton { iconName: "file"; tooltip: Design.UiText.get("打开工作区文件"); onClicked: root.openRequested(root.treePath(root.selectedPath)) }
        }
        ListView {
            id: patch
            visible: !!git.selection
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            reuseItems: true
            model: git.lines
            ScrollBar.vertical: ScrollBar {}
            delegate: TextEdit {
                required property int index
                required property string modelData
                width: patch.width
                id: diffLine
                readonly property var anchor: git.fileEvidence.snapshot ? git.anchorAt(index) : ({})
                readonly property bool annotatable: root.writable && root.chat.workspacePath === root.gitFolder && !!anchor.snapshot
                readonly property bool matched: !!root.origin.messageId && annotatable && (!anchor.oldLine || !anchor.newLine)
                // 行内动作与行高一起扩展，避免32px点击区覆盖相邻代码行。
                height: annotatable ? Math.max(32, implicitHeight) : implicitHeight
                leftPadding: annotatable ? 38 : 10
                Design.IconButton {
                    visible: diffLine.annotatable
                    anchors.left: parent.left
                    implicitWidth: 32; implicitHeight: 32; iconSize: 16
                    iconName: diffLine.matched ? "activity" : "plus"
                    iconColor: diffLine.matched ? Design.Theme.accent : Design.Theme.secondary
                    tooltip: Design.UiText.get("行级批注") + (diffLine.matched ? " · " + Design.UiText.get("匹配 Codex 文件改动") : "")
                    onClicked: review.showLine(git.anchorAt(diffLine.index))
                }
                rightPadding: 10
                topPadding: annotatable ? 8 : 2
                bottomPadding: annotatable ? 8 : 2
                text: modelData
                textFormat: TextEdit.PlainText
                readOnly: true
                selectByMouse: true
                wrapMode: TextEdit.WrapAnywhere
                font.family: Design.Theme.monoFont
                font.bold: root.hunk >= 0 && root.hunks[root.hunk] === index
                font.pixelSize: Design.Theme.captionSize
                color: modelData.startsWith("+++ ") || modelData.startsWith("--- ") || modelData.startsWith("diff ") || modelData.startsWith("index ") ? Design.Theme.secondary
                     : modelData.startsWith("+") ? Design.Theme.tokens.diffAdded
                     : modelData.startsWith("-") ? Design.Theme.danger
                     : modelData.startsWith("@@") ? Design.Theme.accent : Design.Theme.text
            }
        }
        Design.GitActionBar {
            id: actionBar
            Layout.fillWidth: true
            visible: root.writable && git.scope === GitChanges.Local
            folder: visible ? root.gitFolder : ""
            changes: git
        }
    }
}
