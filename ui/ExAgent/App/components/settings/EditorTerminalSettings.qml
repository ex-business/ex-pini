pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
import "ConfigurationCatalog.js" as Catalog

Design.WorkbenchDialog {
    id: dialog
    required property WorkspaceController workspace
    title: "编辑器与终端设置"
    parent: Overlay.overlay; anchors.centerIn: parent; modal: true
    standardButtons: Dialog.Close
    Design.LanguageSettings { id: language; service: dialog.workspace.document && !dialog.workspace.document.largeFile ? dialog.workspace.document.languageService : null }
    Design.EditorDisplaySettings { id: displaySettings }
    Design.TerminalDisplaySettings { id: terminalDisplay }
    Design.TerminalSettings { id: terminal; parent: Overlay.overlay }
    contentItem: ScrollView {
        clip: true; contentWidth: availableWidth
        implicitHeight: Math.min(body.implicitHeight,dialog.maximumBodyHeight)
        ColumnLayout {
            id: body
            width: parent.width; spacing: 14
            Design.InterfaceLabel { Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("统一入口，设置仍由对应模块保存与校验。"); color: Design.Theme.secondary }
            Repeater {
                model: Catalog.editorTerminal
                delegate: ColumnLayout {
                    required property var modelData
                    Layout.fillWidth: true; spacing: 6
                    Design.InterfaceLabel { text: Design.UiText.get(modelData.title); font.weight: Font.Medium }
                    Design.InterfaceLabel { Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get(modelData.scope) + " · " + Design.UiText.get(modelData.effect); color: Design.Theme.secondary }
                    Design.DialogAction {
                        text: Design.UiText.get("打开设置")
                        enabled: modelData.id !== 0 || !!language.service
                        onClicked: { if (modelData.id === 0) language.begin(); else if(modelData.id===3) displaySettings.begin(); else if(modelData.id===4) terminalDisplay.open(); else terminal.open() }
                    }
                }
            }
            Design.InterfaceLabel { Layout.fillWidth: true; visible: !language.service; wrapMode: Text.Wrap; text: Design.UiText.get("请先打开可编辑的源码文件，再配置对应语言服务。"); color: Design.Theme.secondary }
        }
    }
}
