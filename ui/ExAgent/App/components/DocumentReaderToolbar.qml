pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 版本的身份由各领域提供，列表刷新和跳过无权轮次时都不能把下标当成版本号。
ColumnLayout {
    id: root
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
    spacing: 12
    RowLayout {
        Layout.fillWidth: true
        spacing: 4
        Label {
            Layout.fillWidth: true; Layout.minimumWidth: 0
            text: root.title; color: Design.Theme.text
            font.pixelSize: 14; font.weight: Font.Medium
            textFormat: Text.PlainText; elide: Text.ElideRight
        }
        Design.IconButton {
            iconName: "copy"; tooltip: Design.UiText.get("复制文档")
            enabled: root.copyEnabled
            onClicked: root.copyRequested()
        }
        Design.IconButton {
            visible: root.hasOptions; iconName: "dots"; tooltip: Design.UiText.get("文档操作")
            onClicked: root.optionsRequested(this)
        }
        Design.DialogAction {
            visible: root.closable; quiet: true
            text: Design.UiText.get("关闭")
            onClicked: root.closeRequested()
        }
    }
    Flow {
        Layout.fillWidth: true
        spacing: 8
        Design.DialogSelect {
            id: selector
            visible: root.versions.length > 0
            width: 72
            model: root.versions.map(v => "v" + v.revision)
            currentIndex: root.versionIndex
            onModelChanged: Qt.callLater(() => { selector.currentIndex = Qt.binding(() => root.versionIndex) })
            Accessible.name: root.versionLabel
            onActivated: index => { if (index >= 0 && index < root.versions.length) root.versionRequested(index) }
        }
        Design.DialogAction {
            text: Design.UiText.get("目录"); enabled: root.contentsEnabled
            primary: root.contentsOpen
            onClicked: root.contentsRequested()
        }
        Design.DialogAction {
            text: Design.UiText.format("批注 %1", [root.noteCount])
            primary: root.notesOpen
            enabled: root.notesEnabled
            onClicked: root.notesRequested()
        }
        Design.DialogAction { visible: root.historical; text: Design.UiText.get("返回最新版"); onClicked: root.latestRequested() }
        Design.DialogAction {
            visible: root.canResize
            text: Design.UiText.get(root.expanded ? "收起阅读" : "展开阅读")
            onClicked: root.resizeRequested()
        }
    }
}
