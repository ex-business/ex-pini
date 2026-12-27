pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs as Dialogs
import ExAgent.Chat
import ExAgent.App as Design

ColumnLayout {
    id: gallery
    spacing: 16
    readonly property string candidate: AppearanceRegistry.previewId
    readonly property bool previewing: candidate.length > 0
    readonly property var itemData: AppearanceRegistry.themes.find(t => t.id === AppearanceRegistry.theme)
    signal wallpaperRequested()
    property string removalId
    // 离开外观页或关闭弹框时，临时选择不能泄漏到后续会话。
    onVisibleChanged: if (!visible && previewing) AppearanceRegistry.cancelPreview()
    Shortcut {
        enabled: gallery.visible && gallery.previewing
        sequence: "Escape"
        onActivated: AppearanceRegistry.cancelPreview()
    }
    RowLayout {
        Layout.fillWidth: true
        Design.InterfaceLabel {
            Layout.fillWidth: true
            text: Design.UiText.get("主题")
            font.pixelSize: Design.Theme.sectionSize
            font.weight: Font.Medium
        }
        Design.DialogAction {
            text: Design.UiText.get(gallery.width < 470 ? "背景" : "自定义背景")
            onClicked: gallery.wallpaperRequested()
        }
        Design.DialogAction {
            text: Design.UiText.get("导入主题")
            onClicked: importer.open()
        }
        Design.DialogAction {
            text: Design.UiText.get("跟随系统")
            primary: AppearanceRegistry.followSystem
            enabled: !gallery.previewing
            onClicked: AppearanceRegistry.followSystem = !AppearanceRegistry.followSystem
        }
    }
    RowLayout {
        Layout.fillWidth: true
        // 预留确认按钮高度，避免预览和取消时整排主题上下跳动。
        Layout.minimumHeight: Design.Theme.dialogButtonHeight
        Design.InterfaceLabel {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            color: Design.Theme.secondary
            text: gallery.previewing ? Design.UiText.format("正在预览 %1，按 Esc 取消。", [gallery.itemData ? Design.UiText.get(gallery.itemData.name) : ""])
                : AppearanceRegistry.theme !== AppearanceRegistry.selectedId ? Design.UiText.get("当前主题缺少对应模式，暂用系统默认配色。")
                : Design.UiText.get("选择主题预览效果，应用后保留当前会话。")
        }
        Design.DialogAction {
            visible: gallery.previewing
            text: Design.UiText.get("取消")
            onClicked: AppearanceRegistry.cancelPreview()
        }
        Design.DialogAction {
            visible: gallery.previewing
            text: Design.UiText.get("应用主题")
            primary: true
            onClicked: AppearanceRegistry.theme = gallery.candidate
        }
    }
    GridLayout {
        Layout.fillWidth: true
        uniformCellWidths: true
        columns: gallery.width >= 690 ? 3 : gallery.width >= 440 ? 2 : 1
        rowSpacing: 22; columnSpacing: 20
        Repeater {
            model: AppearanceRegistry.themes
            delegate: Design.AppearanceThemeCard {
                required property var modelData
                Layout.fillWidth: true
                themeData: modelData
                selected: AppearanceRegistry.theme === modelData.id
                applied: AppearanceRegistry.selectedId === modelData.id
                onClicked: AppearanceRegistry.previewTheme(modelData.id)
            }
        }
    }
    RowLayout {
        Layout.fillWidth: true
        Design.DialogAction { text: Design.UiText.get("导出主题"); onClicked: exporter.open() }
        Design.DialogAction {
            visible: !!gallery.itemData && gallery.itemData.managed
            text: Design.UiText.get("卸载主题")
            destructive: true
            onClicked: {
                gallery.removalId = gallery.itemData.id
                confirmRemoval.open()
            }
        }
    }
    Dialogs.FileDialog {
        id: importer
        nameFilters: ["Pini (*.pinitheme *.json)"]
        onAccepted: AppearanceRegistry.importTheme(selectedFile)
    }
    Dialogs.FileDialog {
        id: exporter
        fileMode: Dialogs.FileDialog.SaveFile
        defaultSuffix: "pinitheme"
        nameFilters: ["Pini (*.pinitheme)"]
        onAccepted: AppearanceRegistry.exportTheme(selectedFile)
    }
    Dialogs.MessageDialog {
        id: confirmRemoval
        text: Design.UiText.get("将已安装的主题副本移到废纸篓？")
        buttons: Dialogs.MessageDialog.Yes | Dialogs.MessageDialog.No
        onButtonClicked: button => {
            if (button === Dialogs.MessageDialog.Yes && gallery.itemData && gallery.itemData.id === gallery.removalId)
                AppearanceRegistry.uninstallTheme(gallery.removalId)
        }
    }
}
