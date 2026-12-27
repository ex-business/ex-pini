pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

// 页面统一分类；模块化配置保留原有草稿、修订号、权限和审批边界。
Control {
    id: root
    required property QtObject controller
    required property WorkspaceController workspace
    required property var layoutHost
    property int category: 0
    readonly property var categories: ["外观", "布局", "内容显示", "编辑器", "终端", "Agent", "插件"]
    signal builtinConfigurationRequested(string route)
    signal developerToolsRequested(var anchor)
    signal imageSequenceRequested
    visible: false
    function begin(section) {
        category = section === undefined ? 0 : section;
        visible = true;
        forceActiveFocus();
    }
    function finish() {
        visible = false;
    }
    Keys.onEscapePressed: event => {
        // 预览优先消费一次 Esc，第二次才返回工作台。
        if (category === 0 && AppearanceRegistry.previewId.length > 0)
            AppearanceRegistry.cancelPreview()
        else
            finish()
        event.accepted = true;
    }
    palette.window: Design.Theme.background
    palette.windowText: Design.Theme.text
    palette.text: Design.Theme.text
    palette.buttonText: Design.Theme.text
    palette.button: Design.Theme.surface
    palette.base: Design.Theme.surface
    palette.mid: Design.Theme.hover
    palette.accent: Design.Theme.accent
    palette.brightText: Design.Theme.accentForeground
    palette.placeholderText: Design.Theme.muted
    background: Rectangle {
        color: Design.Theme.background
    }
    Design.ChatDisplaySettings {
        id: chatSettings
        projectId: root.controller.currentProjectId
    }
    Design.EditorDisplaySettings {
        id: editorDisplay
    }
    Design.LanguageSettings {
        id: language
        service: root.workspace.document && !root.workspace.document.largeFile ? root.workspace.document.languageService : null
    }
    Design.TerminalDisplaySettings {
        id: terminalDisplay
    }
    Design.TerminalSettings {
        id: terminalSettings
        parent: Overlay.overlay
    }
    Design.AccountProfilesDialog {
        id: accounts
        controller: root.controller
    }
    Design.AgentSettings {
        id: agentSettings
        controller: root.controller
    }
    Design.NativeAgentSettings {
        id: nativeSettings
        controller: root.controller
    }
    function openModule(module) {
        if (module === 0)
            chatSettings.begin();
        else if (module === 1)
            editorDisplay.begin();
        else if (module === 2)
            language.begin();
        else if (module === 3)
            terminalDisplay.open();
        else if (module === 4)
            terminalSettings.open();
        else if (module === 5)
            accounts.open();
        else if (module === 6) {
            if (controller.agent.terminalAgent)
                nativeSettings.open();
            else
                agentSettings.open();
        } else if (module === 7)
            root.category = 6;
        else if (module === 8)
            imageSequenceRequested();
    }
    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        Design.WindowHeadingRow {
            settings: true
            Layout.fillWidth: true
            Design.InterfaceLabel { text: Design.UiText.get("设置"); color: Design.Theme.text; font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium }
            Design.InterfaceLabel { text: Design.UiText.get("此设备"); color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize }
            Item { Layout.fillWidth: true }
            Design.DialogAction { text: Design.UiText.get("返回工作台"); onClicked: root.finish() }
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0
            Rectangle {
                color: Design.Theme.railBackground
                Layout.preferredWidth: root.width < 850 ? 176 : 224
                Layout.fillHeight: true
                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    anchors.topMargin: 24
                    anchors.bottomMargin: 16
                    spacing: 6
                    RowLayout {
                        visible: root.height >= 610
                        Layout.fillWidth: true
                        Layout.bottomMargin: 14
                        Design.BrandMark {
                            navigationMark: true
                            Layout.preferredWidth: 34; Layout.preferredHeight: 34
                        }
                        Text {
                            text: "Pini Agent"; color: Design.Theme.railText
                            font.family: Design.Theme.font; font.pixelSize: Design.Theme.pageTitleSize; font.weight: Font.DemiBold
                        }
                    }
                    Repeater {
                        model: root.categories
                        delegate: Design.SidebarNavigationItem {
                            required property int index
                            required property string modelData
                            Layout.fillWidth: true
                            railStyle: true
                            Layout.minimumWidth: 0
                            iconName: ["sun", "grid", "file", "edit", "terminal", "bot", "plugin"][index]
                            text: Design.UiText.get(modelData)
                            checked: root.category === index
                            onClicked: root.category = index
                        }
                    }
                    Item {
                        Layout.fillHeight: true
                    }
                    Design.DialogCheckBox {
                        Layout.fillWidth: true
                        palette.windowText: Design.Theme.railText
                        text: Design.UiText.get("开发者模式")
                        checked: Design.WorkbenchPreferences.developerMode === 1
                        onToggled: Design.WorkbenchPreferences.developerMode = checked ? 1 : 0
                    }
                    Design.DialogAction {
                        id: developerButton
                        Layout.fillWidth: true
                        visible: Design.WorkbenchPreferences.developerMode === 1
                        text: Design.UiText.get("开发者工具")
                        onClicked: root.developerToolsRequested(developerButton)
                    }
                }
            }
            Rectangle {
                Layout.fillHeight: true
                implicitWidth: 1
                color: Design.Theme.border
            }
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: root.width < 850 ? 16 : 24
                    // 仅切换设置正文，左侧分类和返回按钮始终固定。
                    id: settingsContent
                    transform: Design.EntranceMotion { stationary: true; id: settingsMotion; targetItem: settingsContent; contentKey: String(root.category) }
                    opacity: settingsMotion.contentOpacity
                    // Figma 设置内容最多 944px，宽屏不再把说明与操作拉到两端。
                    anchors.rightMargin: Math.max(root.width < 850 ? 16 : 24, parent.width - 944 - (root.width < 850 ? 16 : 24))
                    spacing: 16
                    Design.InterfaceLabel {
                        text: Design.UiText.get(root.categories[root.category])
                        color: Design.Theme.text
                        font.pixelSize: Design.Theme.pageTitleSize
                        font.weight: Font.DemiBold
                    }
                    Design.InterfaceLabel {
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        color: Design.Theme.secondary
                        visible: root.category !== 0 && root.category !== 6
                        text: Design.UiText.get(root.category === 1 ? "显示与布局即时保存；专业配置按各模块的保存、取消和作用范围生效。" : "设置按模块保存与校验；打开配置后可查看作用范围并保存或取消。")
                    }
                    Design.AppearanceSettingsPane {
                        visible: root.category === 0
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        maximumHeight: height
                    }
                    Design.LayoutSettingsPane {
                        visible: root.category === 1
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        maximumHeight: height
                        host: root.layoutHost
                        onArrangingRequested: root.finish()
                    }
                    Design.SettingsModulePage {
                        visible: root.category >= 2 && root.category <= 5
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        sections: root.category === 2 ? [
                            {
                                title: "聊天显示设置",
                                detail: "正文宽度、行距、代码字号、折叠与跟随；支持全局默认和当前项目覆盖。",
                                module: 0
                            },
                            {
                                title: "图片序列查看器",
                                detail: "选择本地图片目录打开查看器，不改变当前会话的执行设置。",
                                module: 8
                            }
                        ] : root.category === 3 ? [
                            {
                                title: "编辑器显示",
                                detail: "字号与换行仅影响显示，普通及大文件编辑器共用。",
                                module: 1
                            },
                            {
                                title: "语言服务",
                                detail: language.service ? "点击连接后启动本机 stdio LSP；大文件模式不可用。" : "请先打开可编辑的源码文件，再配置对应语言服务。",
                                module: 2,
                                available: !!language.service
                            }
                        ] : root.category === 4 ? [
                            {
                                title: "终端显示",
                                detail: "字号保存后即时应用，运行中的终端继续执行。",
                                module: 3
                            },
                            {
                                title: "终端偏好与主题",
                                detail: "Shell 与启动参数用于新终端；快速命令和 Ghostty／Warp 主题仍由终端模块管理。",
                                module: 4
                            }
                        ] : root.category === 5 ? [
                            {
                                title: "账号与用量",
                                detail: "管理可用账号、模型和用量；当前回合不因切换设置而重放。",
                                module: 5,
                                available: root.controller.projects.writable && !root.controller.previewMode && !root.controller.agent.terminalAgent
                            },
                            {
                                title: "当前会话执行设置",
                                detail: "只作用于当前会话；权限、模型和历史上下文沿用 Agent 模块的校验规则。",
                                module: 6,
                                available: root.controller.projects.writable && !!root.controller.currentSessionId && !root.controller.previewMode && !root.controller.agent.busy
                            }
                        ] : []
                        onModuleRequested: module => root.openModule(module)
                    }
                    Design.PluginManagerPane {
                        visible: root.category === 6
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        controller: root.controller
                        onConfigureRequested: route => root.builtinConfigurationRequested(route)
                    }
                }
            }
        }
    }
}
