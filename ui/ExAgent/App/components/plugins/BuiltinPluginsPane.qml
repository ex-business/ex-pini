pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id: pane
    required property var entries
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
    onVisibleChanged: if (visible) Design.AvatarPlugin.refresh()
    readonly property string avatarInfo: avatar.state === Design.AvatarPlugin.Missing ? "请先安装 ~/Applications/Pini Avatar.app" :
        avatar.state === Design.AvatarPlugin.Failed ? "助手未能正常运行，请检查安装后重试。" :
        "仅共享当前需求的员工显示名、任务数和状态。只启用本机可信的应用，本次会话有效。"
    Design.PluginEntryModel {
        id: pluginRows
        entries: pane.entries.filter(p => (p.name + " " + p.id + " " + p.description).toLowerCase().includes(filter.text.trim().toLowerCase()))
    }
    Design.DialogInput {
        id: filter
        Layout.fillWidth: true
        placeholderText: Design.UiText.get("筛选内置插件")
    }
    Label {
        id: explanation
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        color: Design.Theme.secondary
        text: Design.UiText.get("可用表示模块随宿主装配，不代表正在执行任务。仅已实现安全停止的模块提供启停开关。")
        textFormat: Text.PlainText
    }
    ListView {
        id: list
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: Math.max(100, Math.min(pane.maximumHeight - filter.implicitHeight - explanation.implicitHeight - 2 * pane.spacing, contentHeight))
        clip: true
        spacing: 18
        reuseItems: true
        model: pluginRows
        // 本地插件使用固定表头，避免宿主异步返回时池化出重复的无障碍节点。
        readonly property bool showAvatar: ("pini avatar pini_avatar " + pane.avatarInfo).toLowerCase().includes(filter.text.trim().toLowerCase())
        header: ColumnLayout {
            width: list.width - 14
            height: list.showAvatar ? implicitHeight : 0
            visible: list.showAvatar
            spacing: 8
            RowLayout {
                Layout.fillWidth: true
                Design.InterfaceLabel { Layout.fillWidth: true; text: "Pini Avatar"; font.weight: Font.Medium }
                Design.PluginRuntimeStatus { runtimeState: pane.avatar.state }
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true
                text: Design.UiText.get(pane.avatarInfo)
                color: Design.Theme.secondary
                wrapMode: Text.Wrap
            }
            Flow {
                Layout.fillWidth: true
                spacing: 6
                Design.DialogAction {
                    visible: pane.avatar.state === Design.AvatarPlugin.Running
                    text: Design.UiText.get("显示助手")
                    onClicked: pane.avatar.present(Design.AvatarPlugin.Pinned)
                }
                Design.DialogAction {
                    visible: pane.avatar.state === Design.AvatarPlugin.Running
                    text: Design.UiText.get("切换员工")
                    onClicked: pane.avatar.present(Design.AvatarPlugin.Team)
                }
                Design.DialogAction {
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
            GridLayout {
                Layout.fillWidth: true
                columns: row.width < 620 ? 1 : 2
                columnSpacing: 24
                rowSpacing: 12
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    RowLayout {
                        Layout.fillWidth: true
                        Label {
                            Layout.fillWidth: true
                            text: Design.UiText.get(row.modelData.name)
                            font.pixelSize: 13
                            font.weight: Font.Medium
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
                        font.pixelSize: 12
                        color: Design.Theme.secondary
                    }
                }
                RowLayout {
                    spacing: 8
                    Design.DialogAction {
                        visible: !!row.modelData.configuration
                        // 译文按实际文字宽度保留，英文 Configure 不能被固定的中文宽度截断。
                        Layout.preferredWidth: Math.max(72, implicitWidth)
                        text: Design.UiText.get("配置")
                        Accessible.name: Design.UiText.get("配置") + " · " + Design.UiText.get(row.modelData.name)
                        onClicked: pane.configureRequested(row.modelData.configuration)
                    }
                    Design.IconButton {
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
                font.pixelSize: 12
            }
            ColumnLayout {
                visible: row.expanded
                Layout.fillWidth: true
                spacing: 8
                Label {
                    Layout.fillWidth: true
                    text: row.modelData.id
                    color: Design.Theme.secondary
                    font.pixelSize: 12
                    elide: Text.ElideRight
                }
                Label {
                    Layout.fillWidth: true
                    text: Design.UiText.get("依赖") + " · " + (pane.dependencyNames(row.modelData.dependencies) || Design.UiText.get("无内置插件依赖"))
                    color: Design.Theme.secondary
                    font.pixelSize: 12
                    wrapMode: Text.Wrap
                }
                Label {
                    Layout.fillWidth: true
                    text: Design.UiText.get(row.modelData.stopPolicy)
                    color: Design.Theme.secondary
                    font.pixelSize: 12
                    wrapMode: Text.Wrap
                }
                Design.DialogAction {
                    visible: row.modelData.canDisable === 1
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
