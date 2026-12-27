pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 版本的身份由各领域提供，列表刷新和跳过无权轮次时都不能把下标当成版本号。
GridLayout {
    id: root
    property bool inlineHeader: false
    // 工具栏按实际按钮宽度换行，长标题、历史版本和翻译不能挤掉关闭入口。
    // 单一版本只显示版本号，多版本才占用下拉框空间。预留标题与实际图标宽度。
    // 当前版本失效时保留选择器，允许显式切回仍有权限的版本。
    readonly property bool singleVersion: !inlineHeader && versions.length === 1 && versionIndex === 0
    readonly property bool selectable: versions.length > 1 || (versions.length === 1 && versionIndex !== 0)
    readonly property real toolsWidth: selectable ? selector.width + 8 : 0
    readonly property real headerWidth: 88 + (singleVersion ? revision.implicitWidth + 4 : 0)
        + (copyButton.implicitWidth + 4) * (1 + Number(hasOptions) + Number(closable))
    readonly property real needed: toolsWidth + contentsButton.implicitWidth + notesButton.implicitWidth + 8
        + (historical ? latestButton.implicitWidth + 8 : 0) + (canResize ? resizeButton.implicitWidth + 8 : 0)
    columns: width >= needed + headerWidth + columnSpacing ? 2 : 1
    required property string title
    required property var versions
    required property int versionIndex
    required property string versionLabel
    required property int noteCount
    property bool closable: true
    property bool canResize: false
    property bool expanded: false
    property bool contentsEnabled: true
    property bool contentsOpen: false
    property bool notesOpen: false
    property bool notesEnabled: true
    property bool historical: false
    property bool copyEnabled: true
    property bool hasOptions: false
    signal copyRequested()
    signal closeRequested()
    signal resizeRequested()
    signal notesRequested()
    signal contentsRequested()
    signal versionRequested(int index)
    signal latestRequested()
    signal optionsRequested(var anchor)
    rowSpacing: 12
    columnSpacing: 8
    RowLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 4
        Label {
            Layout.fillWidth: true; Layout.minimumWidth: 0
            text: root.title; color: Design.Theme.text
            font.pixelSize: Design.Theme.sectionSize; font.weight: Font.Medium
            textFormat: Text.PlainText; elide: Text.ElideRight
        }
        Label {
            id: revision
            visible: root.singleVersion
            text: root.singleVersion ? "v" + root.versions[0].revision : ""
            Accessible.name: root.versionLabel + " " + text
            font.pixelSize: Design.Theme.captionSize
            color: Design.Theme.secondary
        }
        Design.IconButton {
            id: copyButton
            iconName: "copy"; tooltip: Design.UiText.get("复制文档")
            enabled: root.copyEnabled
            onClicked: root.copyRequested()
        }
        Design.IconButton {
            visible: root.hasOptions; iconName: "dots"; tooltip: Design.UiText.get("文档操作")
            onClicked: root.optionsRequested(this)
        }
        Design.IconButton {
            visible: root.closable; iconName: "close"
            tooltip: Design.UiText.get("关闭")
            onClicked: root.closeRequested()
        }
    }
    Flow {
        Layout.fillWidth: root.columns === 1
        Layout.preferredWidth: root.columns === 2 ? root.needed : -1
        spacing: 8
        Design.DialogSelect {
            id: selector
            visible: root.selectable
            width: 72
            model: root.versions.map(v => "v" + v.revision)
            currentIndex: root.versionIndex
            onModelChanged: Qt.callLater(() => { selector.currentIndex = Qt.binding(() => root.versionIndex) })
            Accessible.name: root.versionLabel
            onActivated: index => {
                if (index >= 0 && index < root.versions.length) root.versionRequested(index)
                if (root.inlineHeader) currentIndex = Qt.binding(() => root.versionIndex)
            }
        }
        Design.DialogAction {
            id: contentsButton
            quiet: !root.contentsOpen
            text: Design.UiText.get("目录"); enabled: root.contentsEnabled
            primary: root.contentsOpen
            onClicked: root.contentsRequested()
        }
        Design.DialogAction {
            id: notesButton
            quiet: !root.notesOpen
            text: Design.UiText.format("批注 %1", [root.noteCount])
            primary: root.notesOpen
            enabled: root.notesEnabled
            onClicked: root.notesRequested()
        }
        Design.DialogAction { id: latestButton; visible: root.historical; text: Design.UiText.get("返回最新版"); onClicked: root.latestRequested() }
        Design.IconButton {
            id: resizeButton
            visible: root.canResize
            iconName: root.expanded ? "collapse" : "expand"
            tooltip: Design.UiText.get(root.expanded ? "收起阅读" : "展开阅读")
            onClicked: root.resizeRequested()
        }
    }
}
