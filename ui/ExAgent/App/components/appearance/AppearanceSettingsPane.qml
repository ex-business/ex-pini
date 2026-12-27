pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

ScrollView {
    id: pane
    property real maximumHeight: height
    property bool advancedExpanded: false
    property bool wallpaperOpen: false
    onVisibleChanged: if (!visible) {
        wallpaperOpen = false
        pathInput.clear()
        pathRow.visible = false
    }
    onWallpaperOpenChanged: {
        pathInput.clear()
        pathRow.visible = false
    }
    Shortcut {
        enabled: pane.visible
        sequence: "Ctrl+L"
        onActivated: pathButton.clicked()
    }
    clip: true
    implicitHeight: Math.min(body.implicitHeight, pane.maximumHeight)
    contentWidth: availableWidth
    ColumnLayout {
        id: body
        width: parent.width
        spacing: 18
        Design.WallpaperPane {
            id: wallpaper
            onChatChanged: {
                pathInput.clear()
                pathRow.visible = false
            }
            Layout.fillWidth: true
            Layout.maximumWidth: 776
            visible: pane.wallpaperOpen
            onBack: pane.wallpaperOpen = false
        }
        Design.ThemeGallery {
            visible: !pane.wallpaperOpen
            onWallpaperRequested: pane.wallpaperOpen = true
            Layout.fillWidth: true
            Layout.maximumWidth: 776
        }
        Design.DialogAction {
            id: pathButton
            text: Design.UiText.get("从本机路径导入") + (Qt.platform.os === "osx" ? "  ⌘L" : "  Ctrl+L")
            onClicked: {
                pathRow.visible = !pathRow.visible
                if (pathRow.visible) pathInput.forceActiveFocus()
                else pathInput.clear()
            }
        }
        RowLayout {
            id: pathRow
            visible: false
            Layout.fillWidth: true
            Layout.maximumWidth: 776
            TextField {
                id: pathInput
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                placeholderText: Design.UiText.get("本机文件绝对路径")
                Accessible.name: placeholderText
                color: Design.Theme.text
                placeholderTextColor: Design.Theme.secondary
                background: Rectangle {
                    color: Design.Theme.surface
                    radius: 4
                    border.color: pathInput.activeFocus ? Design.Theme.accent : Design.Theme.border
                }
                onAccepted: if (loadFile.enabled) loadFile.clicked()
                Keys.onEscapePressed: pathButton.clicked()
            }
            Design.DialogAction {
                id: loadFile
                text: Design.UiText.get("导入")
                enabled: /^\/(?!\/)|^[A-Za-z]:[\\/]/.test(pathInput.text.trim())
                onClicked: {
                    // 仅接受绝对路径，与文件选择框共用校验、预览和保存逻辑。
                    const path = pathInput.text.trim().replace(/^[A-Za-z]:[\\/]/, s => "/" + s).replace(/\\/g, "/")
                    const url = "file://" + path.split("/").map(segment => encodeURIComponent(segment)).join("/")
                    if (pane.wallpaperOpen) WallpaperStore.choose(wallpaper.chat, 3, url)
                    else AppearanceRegistry.importTheme(url)
                    pathInput.clear()
                }
            }
        }
        Item {
            Layout.preferredHeight: 8
        }
        Design.InterfaceLabel {
            text: Design.UiText.get("显示偏好")
            font.pixelSize: Design.Theme.sectionSize
            font.weight: Font.Medium
            color: Design.Theme.text
        }
        RowLayout {
            Layout.fillWidth: true
            Design.InterfaceLabel {
                Layout.fillWidth: true
                text: Design.UiText.get("界面语言")
                font.weight: Font.Medium
                color: Design.Theme.text
            }
            Design.DialogSelect {
                Layout.preferredWidth: Math.min(196, body.width * 0.5)
                model: AppearanceRegistry.languages.map(item => item.name)
                translateOptions: true
                currentIndex: AppearanceRegistry.languages.findIndex(item => item.id === AppearanceRegistry.language)
                Accessible.name: Design.UiText.get("界面语言")
                onActivated: if (AppearanceRegistry.languages[currentIndex])
                    AppearanceRegistry.language = AppearanceRegistry.languages[currentIndex].id
            }
        }

        RowLayout {
            Layout.fillWidth: true
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4
                Design.InterfaceLabel { text: Design.UiText.get("显示密度"); color: Design.Theme.text; font.weight: Font.Medium }
                Design.InterfaceLabel { Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("仅调整公共控件高度，正文、源码和终端字号保持各自设置。"); color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize }
            }
            Design.DialogSelect {
                Layout.preferredWidth: Math.min(196, body.width * 0.5)
                readonly property int currentHeight: AppearanceRegistry.metrics.controlHeight
                readonly property var choices: [{title:Design.UiText.get("紧凑"),value:32},{title:Design.UiText.get("标准"),value:36},{title:Design.UiText.get("宽松"),value:40}].concat([32,36,40].includes(currentHeight) ? [] : [{title:Design.UiText.get("自定义") + " · " + currentHeight + " px",value:currentHeight}])
                model: choices
                textRole: "title"
                currentIndex: choices.findIndex(row => row.value === currentHeight)
                Accessible.name: Design.UiText.get("显示密度")
                // 复用已有持久化和校验，只覆盖控件高度，不重置其他设计参数。
                onActivated: index => AppearanceRegistry.setMetric("controlHeight", choices[index].value)
            }
        }

        RowLayout {
            Layout.fillWidth: true
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4
                Design.InterfaceLabel {
                    text: Design.UiText.get("界面动画")
                    font.weight: Font.Medium
                }
                Design.InterfaceLabel {
                    text: Design.UiText.get("控制按钮反馈与展开动画，关闭后立即切换。")
                    color: Design.Theme.secondary
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                }
            }
            Design.AppearanceSwitch {
                checked: AppearanceRegistry.motionEnabled
                onToggled: AppearanceRegistry.motionEnabled = checked
                Accessible.name: Design.UiText.get("界面动画")
            }
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true
            visible: !!AppearanceRegistry.configurationError
            text: Design.UiText.error(AppearanceRegistry.configurationError)
            textFormat: Text.PlainText
            color: Design.Theme.warning
            wrapMode: Text.Wrap
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true
            text: Design.UiText.get("作用范围：主题影响工作台、菜单、弹窗及已接入的内容块；终端 ANSI、源码语法色和文档批注由各自模块管理。")
            wrapMode: Text.Wrap
            color: Design.Theme.secondary
            textFormat: Text.PlainText
        }
        Design.DialogAction {
            text: Design.UiText.get(pane.advancedExpanded ? "收起高级设置" : "高级设置")
            onClicked: pane.advancedExpanded = !pane.advancedExpanded
        }
        // 主题扩展信息按需展示，默认让主题选择和动画设置保持清晰。
        ColumnLayout {
            visible: pane.advancedExpanded
            Layout.fillWidth: true
            spacing: 12
            Design.AppearanceMetrics {
                Layout.fillWidth: true
            }
            RowLayout {
                Layout.fillWidth: true
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    text: Design.UiText.get("自定义主题")
                    font.weight: Font.Medium
                }
                Design.DialogAction {
                    text: Design.UiText.get("打开主题目录")
                    onClicked: Qt.openUrlExternally(AppearanceRegistry.prepareExtensionDirectory())
                }
                Design.DialogAction {
                    text: Design.UiText.get("重新加载")
                    onClicked: AppearanceRegistry.reloadThemes()
                }
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true
                text: Design.UiText.get("将 JSON 主题包放入此目录后重新加载。支持配色、字体、控件尺寸与动画时长。")
                color: Design.Theme.secondary
                wrapMode: Text.Wrap
            }
            TextEdit {
                Layout.fillWidth: true
                text: AppearanceRegistry.extensionPath
                textFormat: TextEdit.PlainText
                readOnly: true
                selectByMouse: true
                wrapMode: TextEdit.WrapAnywhere
                font.pixelSize: Design.Theme.captionSize
                color: Design.Theme.muted
            }
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true
            visible: AppearanceRegistry.warnings.length > 0
            text: AppearanceRegistry.warnings.join("\n")
            textFormat: Text.PlainText
            color: Design.Theme.warning
            wrapMode: Text.Wrap
        }
    }
}
