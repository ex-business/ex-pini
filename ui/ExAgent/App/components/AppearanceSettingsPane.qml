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
    clip: true
    implicitHeight: Math.min(body.implicitHeight, pane.maximumHeight)
    contentWidth: availableWidth
    ColumnLayout {
        id: body
        width: parent.width
        spacing: 18
        Design.InterfaceLabel {
            text: Design.UiText.get("主题")
            font.pixelSize: 14
            font.weight: Font.Medium
            color: Design.Theme.text
        }
        GridLayout {
            Layout.fillWidth: true
            uniformCellWidths: true
            columns: body.width < 460 ? 1 : 2
            Layout.maximumWidth: 504
            rowSpacing: 12
            columnSpacing: 12
            Repeater {
                model: AppearanceRegistry.themes
                delegate: Design.AppearanceThemeCard {
                    required property var modelData
                    Layout.fillWidth: true
                    themeData: modelData
                    selected: AppearanceRegistry.theme === modelData.id
                    onClicked: AppearanceRegistry.theme = modelData.id
                }
            }
        }
        Item {
            Layout.preferredHeight: 8
        }
        Design.InterfaceLabel {
            text: Design.UiText.get("显示偏好")
            font.pixelSize: 14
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
                Design.InterfaceLabel { Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("仅调整公共控件高度，正文、源码和终端字号保持各自设置。"); color: Design.Theme.secondary; font.pixelSize: 12 }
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
                font.pixelSize: 12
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
