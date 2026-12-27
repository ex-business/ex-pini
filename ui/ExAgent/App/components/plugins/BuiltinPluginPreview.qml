pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id: preview
    objectName: "builtinPluginPreview"
    required property Design.PluginPreviewGuide guide
    required property var entry
    required property string dependencies
    readonly property var topic: guide.details(entry.id)
    readonly property bool diff: entry.id === "diff_review"
    property int currentTab: 0
    property bool docked: false
    signal closeRequested()
    signal dismissed()
    spacing: 12
    // 只在切换插件时入场，目录轮询和批注输入不重播动画。
    transform: Design.EntranceMotion { id: enter; targetItem: preview; horizontal: true; contentKey: preview.entry.id }
    opacity: enter.contentOpacity
    Keys.onEscapePressed: event => { preview.dismissed(); event.accepted = true }
    onCurrentTabChanged: scroll.contentY = 0

    component Caption: Design.InterfaceLabel {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Design.Theme.secondary
    }
    RowLayout {
        Layout.fillWidth: true
        Design.IconButton {
            id: backButton
            iconName: "back"
            tooltip: Design.UiText.get("内置插件")
            onClicked: preview.dismissed()
        }
        Caption {
            text: preview.guide.label("插件预览", "Plugin preview")
            font.weight: Font.DemiBold
            font.pixelSize: Design.Theme.sectionSize
            color: Design.Theme.text
        }
        Design.PluginRuntimeStatus {
            visible: preview.entry.runtimeState !== undefined
            runtimeState: preview.entry.runtimeState ?? 0
            activeTasks: preview.entry.activeTasks ?? 0
        }
        Design.IconButton {
            visible: preview.docked
            iconName: "close"
            tooltip: preview.guide.label("关闭插件预览", "Close preview")
            onClicked: preview.closeRequested()
        }
    }
    Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.divider }
    Flickable {
        id: scroll
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        contentWidth: width
        contentHeight: body.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar {}
        ColumnLayout {
            id: body
            transform: Design.EntranceMotion { id: sectionMotion; targetItem: body; stationary: true; contentKey: String(preview.currentTab) }
            opacity: sectionMotion.contentOpacity
            width: Math.max(0, Math.min(800, scroll.width - 18))
            x: Math.max(0, (scroll.width - width) / 2)
            spacing: 16
            RowLayout {
                Layout.fillWidth: true
                spacing: 12
                Rectangle {
                    implicitWidth: 48
                    implicitHeight: 48
                    radius: 13
                    color: Design.Theme.accent
                    Design.Icon {
                        width: 26
                        height: 26
                        anchors.centerIn: parent
                        color: Design.Theme.accentForeground
                        name: preview.topic.icon
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    Caption {
                        text: Design.UiText.get(preview.entry.name)
                        font.pixelSize: Design.Theme.pageTitleSize
                        font.weight: Font.DemiBold
                        color: Design.Theme.text
                    }
                    Caption {
                        text: preview.diff ? preview.guide.label("逐行核对修改，把意见留在对应的代码旁。", "Review changes and leave comments on the relevant lines.")
                                           : Design.UiText.get(preview.entry.description)
                    }
                }
            }
            Flow {
                Layout.fillWidth: true
                spacing: 8
                Repeater {
                    model: [preview.guide.label("功能预览", "Preview"), preview.guide.label("使用方法", "How to use"), preview.guide.label("依赖与权限", "Access and dependencies")]
                    delegate: AbstractButton {
                        id: tabButton
                        required property int index
                        required property string modelData
                        readonly property bool selected: preview.currentTab === index
                        text: modelData
                        Accessible.name: text
                        Accessible.role: Accessible.PageTab
                        Accessible.selected: selected
                        implicitWidth: contentItem.implicitWidth + leftPadding + rightPadding
                        implicitHeight: contentItem.implicitHeight + topPadding + bottomPadding
                        leftPadding: 6
                        rightPadding: 6
                        topPadding: 9
                        bottomPadding: 9
                        hoverEnabled: true
                        onClicked: preview.currentTab = index
                        contentItem: Design.InterfaceLabel {
                            text: tabButton.text
                            color: tabButton.selected || tabButton.hovered ? Design.Theme.accent : Design.Theme.secondary
                            font.weight: tabButton.selected ? Font.DemiBold : Font.Medium
                        }
                        background: Rectangle {
                            radius: 6
                            color: tabButton.hovered ? Design.Theme.hover : "transparent"
                            border.color: tabButton.visualFocus ? Design.Theme.accent : "transparent"
                            Rectangle {
                                anchors.bottom: parent.bottom
                                width: parent.width
                                height: 2
                                color: Design.Theme.accent
                                opacity: tabButton.selected ? 1 : 0
                                Behavior on opacity { NumberAnimation { duration: Design.Theme.pressDuration } }
                            }
                        }
                    }
                }
            }
            // 示例编辑区随预览生命周期销毁；切换说明页签不会重建未提交的示例。
            Loader {
                Layout.fillWidth: true
                active: preview.diff
                visible: active && preview.currentTab === 0
                sourceComponent: Design.DiffReviewSample {
                    guide: preview.guide
                    onRevealComment: {
                        if (preview.visible && preview.currentTab === 0)
                            scroll.contentY = Math.max(0, scroll.contentHeight - scroll.height)
                    }
                }
            }
            Rectangle {
                visible: !preview.diff && preview.currentTab === 0
                Layout.fillWidth: true
                implicitHeight: example.implicitHeight + 32
                radius: 12
                color: Qt.alpha(Design.Theme.accent, 0.065)
                ColumnLayout {
                    id: example
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 8
                    Caption {
                        text: preview.guide.label("使用场景", "Use case")
                        color: Design.Theme.accent
                        font.weight: Font.DemiBold
                    }
                    Caption {
                        text: preview.topic.first + " " + preview.topic.next
                        color: Design.Theme.text
                    }
                    Caption { text: preview.topic.scope }
                }
            }
            ColumnLayout {
                visible: preview.currentTab === 1
                Layout.fillWidth: true
                spacing: 16
                Repeater {
                    model: preview.diff
                        ? [preview.topic.first,
                           preview.guide.label("点击第 18 行的加号，写下修改意见，再保存批注。", "Select + beside line 18, enter feedback and save it."),
                           preview.guide.label("核对文件、行号和接收方。此示例不提供发送操作。", "Check the file, line and recipient. Sending is unavailable in the sample.")]
                        : [preview.topic.first, preview.topic.next]
                    delegate: RowLayout {
                        id: step
                        required property int index
                        required property string modelData
                        Layout.fillWidth: true
                        spacing: 12
                        Rectangle {
                            implicitWidth: 30
                            implicitHeight: 30
                            radius: 15
                            color: Qt.alpha(Design.Theme.accent, 0.1)
                            Design.InterfaceLabel {
                                anchors.centerIn: parent
                                text: String(step.index + 1)
                                color: Design.Theme.accent
                                font.weight: Font.DemiBold
                            }
                        }
                        Caption { text: step.modelData; color: Design.Theme.text }
                    }
                }
                Design.DialogAction {
                    visible: preview.diff
                    text: preview.guide.label("试写示例批注", "Try an example comment")
                    onClicked: preview.currentTab = 0
                }
            }
            ColumnLayout {
                visible: preview.currentTab === 2
                Layout.fillWidth: true
                spacing: 8
                Caption { text: Design.UiText.get("依赖"); font.weight: Font.DemiBold; color: Design.Theme.text }
                Caption { text: preview.dependencies || Design.UiText.get("无内置插件依赖") }
                Caption {
                    text: preview.guide.label("实际使用时", "When using the plugin")
                    font.weight: Font.DemiBold
                    color: Design.Theme.text
                    Layout.topMargin: 8
                }
                Caption { text: preview.topic.scope }
                Caption { text: Design.UiText.get(preview.entry.stopPolicy || ""); visible: !!text }
                Caption { text: Design.UiText.get(preview.entry.stopReason || ""); visible: !!text; color: Design.Theme.danger }
                Caption { text: preview.entry.id; font.family: Design.Theme.monoFont; font.pixelSize: Design.Theme.captionSize }
            }
        }
    }
    RowLayout {
        Layout.fillWidth: true
        spacing: 8
        Design.Icon { name: "shield" }
        Caption {
            font.pixelSize: Design.Theme.captionSize
            text: preview.diff ? preview.guide.label("仅使用示例文件。退出预览即清空批注，不会发送。", "Sample file only. Comments clear on exit and are never sent.")
                               : preview.guide.label("预览仅介绍用法，不执行插件或更改设置。", "Previewing does not run the plugin or change settings.")
        }
    }
    Component.onCompleted: backButton.forceActiveFocus()
}
