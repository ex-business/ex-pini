pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id: pane
    spacing: 8
    required property var entries
    property bool previewOnly: false
    signal closeRequested()
    function focusSearch() { filter.forceActiveFocus() }
    property real maximumHeight: 420
    signal configureRequested(string route)
    signal enabledRequested(var entry)
    function dependencyNames(ids) {
        return ids.map(id => {
            const item = pane.entries.find(p => p.id === id);
            return item ? Design.UiText.get(item.name) : id;
        }).join(" · ");
    }
    // 动画插件属于这台桌面，不把安装及进程状态写入共享 Runtime。
    readonly property var avatar: Design.AvatarPlugin
    // 本机独立应用随窗口启停，不注册为共享服务，也不向远程后台写入启用状态。
    readonly property var browserPlugin: Design.AgentBrowserPlugin
    readonly property var catalogEntries: previewOnly ? [{
        id: "pini_agent_browser",
        name: previewGuide.label("Agent 浏览器", "Agent Browser"),
        description: previewGuide.label("在临时窗口勾选网页内容，与当前 Agent 协作。", "Select page items for your Agent in a temporary window."),
        dependencies: [], runtimeState: browserPlugin.state, activeTasks: 0,
        stopPolicy: previewGuide.label("关闭窗口、停用或切换会话将清除临时浏览数据。", "Closing, disabling or switching sessions clears temporary data.")
    }].concat(entries) : entries
    onVisibleChanged: {
        if (visible) { Design.AvatarPlugin.refresh(); if (previewOnly) browserPlugin.refresh() }
        else previewId = ""
    }
    Design.PluginPreviewGuide { id: previewGuide }
    property string previewId: ""
    readonly property var previewEntry: {
        if (!previewId) return null
        if (previewId === "pini_avatar")
            return {id: previewId, name: "Pini Avatar", description: previewGuide.label("在桌面显示当前需求的协作状态。", "Show team activity on your desktop."),
                    dependencies: [], runtimeState: avatar.state, stopPolicy: avatarInfo}
        return catalogEntries.find(p => p.id === previewId) || null
    }
    // 以实时目录的稳定标识定位，轮询更新状态时不替换正在输入的预览页。
    Loader {
        id: previewLoader
        active: !!pane.previewEntry
        visible: active
        Layout.fillWidth: true
        Layout.fillHeight: true
        sourceComponent: Design.BuiltinPluginPreview {
            guide: previewGuide
            docked: pane.previewOnly
            onCloseRequested: pane.closeRequested()
            entry: pane.previewEntry || ({ id: "", name: "", description: "" })
            dependencies: pane.dependencyNames(entry.dependencies || [])
            onDismissed: {
                pane.previewId = ""
                filter.forceActiveFocus()
            }
        }
    }
    readonly property string avatarInfo: avatar.state === Design.AvatarPlugin.Missing ? "请先安装 ~/Applications/Pini Avatar.app" :
        avatar.state === Design.AvatarPlugin.Failed ? "助手未能正常运行，请检查安装后重试。" :
        "仅共享当前需求的员工显示名、任务数和状态。只启用本机可信的应用，本次会话有效。"
    Design.PluginEntryModel {
        id: pluginRows
        // 有离线可交互示例的内置项优先展示，设置页沿用原顺序。
        entries: (pane.previewOnly ? pane.catalogEntries.slice().sort((a,b) =>
            Number(b.id === "diff_review") - Number(a.id === "diff_review")) : pane.catalogEntries).filter(p => {
            const query = filter.text.trim().toLowerCase()
            if (!query) return true
            const usage = previewGuide.details(p.id)
            return [p.name, p.id, p.description, Design.UiText.get(p.name), Design.UiText.get(p.description), usage.first, usage.next]
                .join(" ").toLowerCase().includes(query)
        })
    }
    Design.DialogInput {
        id: filter
        visible: !previewLoader.active
        Layout.fillWidth: true
        placeholderText: previewGuide.label("按名称或用途搜索，例如「批注」", "Search by name or use, e.g. comment")
    }
    Design.InterfaceLabel {
        id: explanation
        font.pixelSize: Design.Theme.captionSize
        visible: !previewLoader.active && !pane.previewOnly
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        color: Design.Theme.secondary
        text: previewGuide.label("先预览使用方法，再按需配置。可用表示模块已装配，运行状态单独显示。", "Preview a plugin before configuring it. Available means loaded. Running status is shown separately.")
        textFormat: Text.PlainText
    }
    ListView {
        id: list
        visible: !previewLoader.active
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: Math.max(100, Math.min(pane.maximumHeight - filter.implicitHeight - explanation.implicitHeight - 2 * pane.spacing, contentHeight))
        clip: true
        spacing: 12
        reuseItems: true
        model: pluginRows
        // 本地插件使用固定表头，避免宿主异步返回时池化出重复的无障碍节点。
        readonly property bool showAvatar: ("pini avatar pini_avatar " + pane.avatarInfo + " " + Design.UiText.get(pane.avatarInfo) + " " + previewGuide.details("pini_avatar").first).toLowerCase().includes(filter.text.trim().toLowerCase())
        // 预览首屏展示可实际操作的示例，设置页继续保留助手管理入口在首位。
        header: pane.previewOnly ? null : avatarSection
        footer: pane.previewOnly ? avatarSection : null
        Component {
            id: avatarSection
            ColumnLayout {
            width: list.width - 14
            height: list.showAvatar ? implicitHeight : 0
            visible: list.showAvatar
            spacing: 8
            RowLayout {
                Layout.fillWidth: true
                // 助手的操作独立排列，标题和说明沿用其他内置插件的文字层级。
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    text: "Pini Avatar"
                    font.pixelSize: Design.Theme.sectionSize
                    font.weight: Font.DemiBold
                }
                Design.PluginRuntimeStatus { runtimeState: pane.avatar.state }
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true
                text: Design.UiText.get(pane.avatarInfo)
                font.pixelSize: Design.Theme.captionSize
                color: Design.Theme.secondary
                wrapMode: Text.Wrap
            }
            Flow {
                Layout.fillWidth: true
                spacing: 8
                Design.DialogAction {
                    text: previewGuide.label("功能预览", "Preview")
                    Accessible.name: text + " · Pini Avatar"
                    onClicked: pane.previewId = "pini_avatar"
                }
                Design.DialogAction {
                    visible: !pane.previewOnly && pane.avatar.state === Design.AvatarPlugin.Running
                    text: Design.UiText.get("显示助手")
                    onClicked: pane.avatar.present(Design.AvatarPlugin.Pinned)
                }
                Design.DialogAction {
                    visible: !pane.previewOnly && pane.avatar.state === Design.AvatarPlugin.Running
                    text: Design.UiText.get("切换员工")
                    onClicked: pane.avatar.present(Design.AvatarPlugin.Team)
                }
                Design.DialogAction {
                    visible: !pane.previewOnly
                    enabled: pane.avatar.state !== Design.AvatarPlugin.Changing
                    text: Design.UiText.get(pane.avatar.state === Design.AvatarPlugin.Missing ? "重新检查" :
                        pane.avatar.state === Design.AvatarPlugin.Running ? "停用插件" : "启用插件")
                    Accessible.name: text + " · Pini Avatar"
                    onClicked: {
                        if (pane.avatar.state === Design.AvatarPlugin.Missing) pane.avatar.refresh()
                        else if (pane.avatar.state === Design.AvatarPlugin.Running) pane.avatar.stop()
                        else pane.avatar.start()
                    }
                }
            }
            Rectangle {
                Layout.fillWidth: true
                Layout.bottomMargin: 18
                color: Design.Theme.divider
                implicitHeight: 1
            }
        }
        }
        ScrollBar.vertical: ScrollBar {}
        delegate: ColumnLayout {
            id: row
            required property var payload
            readonly property var modelData: payload
            property bool expanded: false
            property string payloadIdentity: ""
            onPayloadChanged: {const identity=payload?.id || "";if(identity!==payloadIdentity){expanded=false;payloadIdentity=identity}}
            width: ListView.view.width - 14
            spacing: 8
            readonly property bool featured: pane.previewOnly && modelData.id === "diff_review" && !filter.text.trim()
            // 仅用本地静态片段说明用途，点击后进入原有离线批注示例。
            Loader {
                active: row.featured
                visible: active
                Layout.fillWidth: true
                sourceComponent: Rectangle {
                    implicitHeight: featuredContent.implicitHeight + 32
                    color: Qt.alpha(Design.Theme.accent, 0.055)
                    border.color: Qt.alpha(Design.Theme.accent, 0.16)
                    radius: 14
                    ColumnLayout {
                        id: featuredContent
                        x: 16
                        y: 16
                        width: parent.width - 32
                        spacing: 10
                        RowLayout {
                            Layout.fillWidth: true
                            Design.Icon { name: "diff"; color: Design.Theme.accent }
                            Design.InterfaceLabel {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: Design.UiText.get(row.modelData.name)
                                font.pixelSize: Design.Theme.pageTitleSize
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }
                            Design.PluginRuntimeStatus {
                                runtimeState: row.modelData.runtimeState
                                activeTasks: row.modelData.activeTasks
                            }
                        }
                        Design.InterfaceLabel {
                            Layout.fillWidth: true
                            text: previewGuide.label("在第 18 行试写一条批注，预览发送内容。", "Try commenting on line 18 and preview the message.")
                            color: Design.Theme.secondary
                            wrapMode: Text.Wrap
                        }
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: snippet.implicitHeight + 16
                            radius: 8
                            color: Design.Theme.background
                            ColumnLayout {
                                id: snippet
                                x: 12
                                y: 8
                                width: parent.width - 24
                                spacing: 4
                                Repeater {
                                    model: ["style.css", "17  − outline: none;", "18  + outline: 3px solid #345BFF;", "19  + outline-offset: 3px;"]
                                    delegate: Design.InterfaceLabel {
                                        required property int index
                                        required property string modelData
                                        Layout.fillWidth: true
                                        font.family: Design.Theme.monoFont
                                        font.pixelSize: Design.Theme.captionSize
                                        text: modelData
                                        wrapMode: Text.Wrap
                                        color: index === 0 ? Design.Theme.text : index === 1 ? Design.Theme.danger
                                               : Design.Theme.success
                                    }
                                }
                            }
                        }
                        Design.DialogAction {
                            text: previewGuide.label("预览插件", "Preview plugin")
                            primary: true
                            onClicked: pane.previewId = row.modelData.id
                        }
                    }
                }
            }
            GridLayout {
                visible: !row.featured
                Layout.fillWidth: true
                columns: !pane.previewOnly && row.width < 620 ? 1 : 2
                columnSpacing: 24
                rowSpacing: 12
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 9
                        Rectangle {
                            implicitWidth: 32; implicitHeight: 32
                            radius: 9
                            color: Design.Theme.messageSurface
                            Design.Icon {
                                width: 18; height: 18
                                anchors.centerIn: parent
                                name: previewGuide.details(row.modelData.id).icon
                                color: Design.Theme.accent
                            }
                        }
                        Label {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: Design.UiText.get(row.modelData.name)
                            font.pixelSize: Design.Theme.sectionSize
                            font.weight: Font.DemiBold
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: Design.Theme.text
                        }
                        Design.PluginRuntimeStatus {
                            runtimeState: row.modelData.runtimeState
                            activeTasks: row.modelData.activeTasks
                        }
                    }
                    Label {
                        Layout.fillWidth: true
                        text: Design.UiText.get(row.modelData.description)
                        wrapMode: Text.Wrap
                        maximumLineCount: row.expanded ? 100 : 2
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        font.pixelSize: Design.Theme.captionSize
                        color: Design.Theme.secondary
                    }
                }
                Flow {
                    Layout.fillWidth: !pane.previewOnly && row.width < 620
                    Layout.preferredWidth: !pane.previewOnly && row.width < 620 ? row.width : previewAction.implicitWidth + (configureAction.visible ? configureAction.implicitWidth + spacing : 0) + (expandAction.visible ? expandAction.implicitWidth + spacing : 0)
                    spacing: 8
                    Design.DialogAction {
                        id: previewAction
                        text: pane.previewOnly ? previewGuide.label("预览","Preview") : previewGuide.label("功能预览", "Preview")
                        Accessible.name: text + " · " + Design.UiText.get(row.modelData.name)
                        primary: row.modelData.id === "diff_review"
                        onClicked: pane.previewId = row.modelData.id
                    }
                    Design.DialogAction {
                        id: configureAction
                        visible: !pane.previewOnly && !!row.modelData.configuration
                        text: Design.UiText.get("配置")
                        Accessible.name: Design.UiText.get("配置") + " · " + Design.UiText.get(row.modelData.name)
                        onClicked: pane.configureRequested(row.modelData.configuration)
                    }
                    Design.IconButton {
                        id: expandAction
                        visible: !pane.previewOnly
                        iconName: row.expanded ? "chevrons" : "right"
                        iconSize: 16
                        tooltip: Design.UiText.get(row.expanded ? "收起详情" : "插件详情")
                        onClicked: row.expanded = !row.expanded
                    }
                }
            }
            Label {
                visible: !!row.modelData.stopReason
                Layout.fillWidth: true
                text: Design.UiText.get(row.modelData.stopReason)
                color: Design.Theme.danger
                wrapMode: Text.Wrap
                font.pixelSize: Design.Theme.captionSize
            }
            ColumnLayout {
                visible: row.expanded && !pane.previewOnly
                Layout.fillWidth: true
                spacing: 8
                Label {
                    Layout.fillWidth: true
                    text: row.modelData.id
                    color: Design.Theme.secondary
                    font.pixelSize: Design.Theme.captionSize
                    elide: Text.ElideRight
                }
                Label {
                    Layout.fillWidth: true
                    text: Design.UiText.get("依赖") + " · " + (pane.dependencyNames(row.modelData.dependencies) || Design.UiText.get("无内置插件依赖"))
                    color: Design.Theme.secondary
                    font.pixelSize: Design.Theme.captionSize
                    wrapMode: Text.Wrap
                }
                Label {
                    Layout.fillWidth: true
                    text: Design.UiText.get(row.modelData.stopPolicy)
                    color: Design.Theme.secondary
                    font.pixelSize: Design.Theme.captionSize
                    wrapMode: Text.Wrap
                }
                Design.DialogAction {
                    visible: !pane.previewOnly && row.modelData.canDisable === 1
                    text: Design.UiText.get(row.modelData.enabled === 1 ? "停用插件" : "启用插件")
                    enabled: row.modelData.canChangeEnabled === 1 && (row.modelData.enabled === 0 || !row.modelData.stopReason)
                    onClicked: pane.enabledRequested(row.modelData)
                }
            }
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Design.Theme.border
            }
        }
        Label {
            visible: list.count === 0 && !list.showAvatar
            width: list.width
            text: Design.UiText.get("没有匹配的内置插件")
            horizontalAlignment: Text.AlignHCenter
            color: Design.Theme.secondary
        }
    }
}
