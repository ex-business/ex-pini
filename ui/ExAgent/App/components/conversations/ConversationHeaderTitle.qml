pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import ExAgent.App as Design

// 归属、标题和工具共享同一基线，业务面板只提供自己的操作。
Design.WindowHeadingRow {
    id: root
    required property string title
    property string subtitle: ""
    property string projectLabel: ""
    readonly property bool showProject: !!projectLabel && lineWidth >= 910
    property Component breadcrumb: null
    property bool linked: false
    property string backLabel: ""
    property alias actions: buttons.data
    signal backRequested()
    spacing: 10
    Design.IconButton { visible: !!root.backLabel; iconName: "back"; tooltip: root.backLabel; onClicked: root.backRequested() }
    RowLayout {
        id: projectCrumb
        visible: root.showProject
        spacing: 8
        Design.Icon { name: "folder"; color: Design.Theme.secondary; Layout.preferredWidth: 16; Layout.preferredHeight: 16 }
        Design.InterfaceLabel {
            Layout.minimumWidth: 0
            Layout.maximumWidth: Math.min(155, root.lineWidth * 0.14)
            text: root.projectLabel
            textFormat: Text.PlainText
            color: Design.Theme.secondary
            font.pixelSize: Design.Theme.bodySize
            elide: Text.ElideRight
        }
        Design.Icon { name: "right"; color: Design.Theme.muted; Layout.preferredWidth: 14; Layout.preferredHeight: 14 }
    }
    Design.InterfaceLabel {
        Layout.minimumWidth: 0
        Layout.maximumWidth: Math.max(0, root.lineWidth - buttons.implicitWidth
            - (originText.visible ? Math.min(originText.implicitWidth, originText.Layout.maximumWidth) + 10 : 0)
            - (root.backLabel ? 60 : 16) - path.Layout.preferredWidth
            - (root.showProject ? projectCrumb.implicitWidth + 16 : 0))
        // 一句话需求的完整原文保留在会话与悬浮提示中，面包屑优先显示首个完整分句。
        readonly property string firstClause: root.title.split(/[，。！？\n]/, 1)[0].trim()
        text: (root.projectLabel || originText.visible) && root.title.length > 26 && firstClause.length >= 6
              ? firstClause : root.title
        textFormat: Text.PlainText
        elide: Text.ElideRight
        Accessible.name: root.title
        HoverHandler { id: titleHover }
        ToolTip.visible: titleHover.hovered && (truncated || text !== root.title)
        ToolTip.delay: 450
        ToolTip.text: root.title.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
        font.pixelSize: Design.Theme.sectionSize; font.weight: Font.DemiBold; color: Design.Theme.text
    }
    Loader {
        id: path
        active: !!root.breadcrumb
        visible: active
        Layout.preferredWidth: active ? Math.min(230, root.lineWidth * 0.32) : 0
        Layout.minimumWidth: 0
        Layout.preferredHeight: 24
        sourceComponent: root.breadcrumb
    }
    Design.InterfaceLabel {
        // 先给来源留出可读宽度，避免长需求只留下项目编号。
        id: originText
        Layout.maximumWidth: root.lineWidth * 0.25
        Layout.minimumWidth: 0
        visible: !root.showProject && !root.breadcrumb && root.lineWidth >= 620 && !!root.subtitle
        text: root.subtitle; textFormat: Text.PlainText; elide: Text.ElideRight
        font.pixelSize: Design.Theme.captionSize; color: root.linked ? Design.Theme.accent : Design.Theme.secondary
    }
    Item { Layout.fillWidth: true; Layout.minimumWidth: 0 }
    RowLayout { id: buttons; spacing: 4 }
}
