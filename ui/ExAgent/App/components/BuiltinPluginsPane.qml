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
            visible: list.count === 0
            width: list.width
            text: Design.UiText.get("没有匹配的内置插件")
            horizontalAlignment: Text.AlignHCenter
            color: Design.Theme.secondary
        }
    }
}
