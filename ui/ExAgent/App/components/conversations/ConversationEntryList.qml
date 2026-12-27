pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 仅显示宿主筛选后的任职，点击只打开会话，不发消息或应用配置。
ColumnLayout {
    id: root
    required property var contexts
    required property string title
    required property string description
    signal chosen(string binding)
    property bool compact: false
    // 同名或一人多岗时保留任职说明，避免仅凭姓名选择错误的会话。
    readonly property bool distinguish: compact && new Set(contexts.map(c => c.employeeName || c.label)).size < contexts.length
    readonly property int rowHeight: !compact ? 64 : distinguish ?
        Math.max(56, Design.Theme.bodySize + Design.Theme.captionSize + 26) : Math.max(36, Design.Theme.bodySize + 16)
    spacing: compact ? 0 : 12

    Design.InterfaceLabel {
        Layout.fillWidth: true
        visible: !!root.title
        text: root.title
        font.pixelSize: Design.Theme.pageTitleSize
        font.weight: Font.Medium
        color: Design.Theme.text
        wrapMode: Text.Wrap
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        visible: !!root.description
        text: root.description
        font.pixelSize: Design.Theme.bodySize
        color: Design.Theme.secondary
        wrapMode: Text.Wrap
    }
    ListView {
        id: choices
        Layout.fillWidth: true
        Layout.minimumHeight: 0
        Layout.fillHeight: true
        Layout.topMargin: root.compact ? 0 : 8
        clip: true
        model: root.contexts
        spacing: root.compact ? 2 : 4
        activeFocusOnTab: root.compact
        keyNavigationEnabled: true
        Keys.onReturnPressed: event => {
            if (root.compact && !event.isAutoRepeat && currentItem && root.contexts[currentIndex])
                root.chosen(root.contexts[currentIndex].binding)
        }
        Keys.onEnterPressed: event => {
            if (root.compact && !event.isAutoRepeat && currentItem && root.contexts[currentIndex])
                root.chosen(root.contexts[currentIndex].binding)
        }
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar {}
        delegate: ItemDelegate {
            id: entry
            required property var modelData
            readonly property string actionLabel: Design.UiText.get(modelData.session ? "继续会话" : "开始会话")
            width: choices.width - (root.compact ? 6 : 12)
            height: root.rowHeight
            verticalPadding: root.compact ? 4 : 8
            hoverEnabled: true
            activeFocusOnTab: true
            leftPadding: 12
            rightPadding: 12
            Accessible.name: actionLabel + " · " + modelData.label
            Accessible.onPressAction: root.chosen(modelData.binding)
            onClicked: root.chosen(modelData.binding)
            background: Rectangle {
                radius: Design.Theme.controlRadius
                Design.HoverTint on color {}
                color: entry.hovered || entry.visualFocus || (root.compact && choices.activeFocus && entry.ListView.isCurrentItem)
                    ? Design.Theme.hover : Qt.alpha(Design.Theme.hover, 0)
                border.color: entry.visualFocus ? Design.Theme.accent : "transparent"
            }
            contentItem: RowLayout {
                spacing: 12
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: root.compact ? 1 : 4
                    Design.EmployeeIdentity {
                        Layout.fillWidth: true
                        name: entry.modelData.employeeName || entry.modelData.label
                    }
                    Design.InterfaceLabel {
                        Layout.fillWidth: true
                        visible: !root.compact || root.distinguish
                        Layout.leftMargin: 32
                        text: {
                            const label = entry.modelData.label
                            const suffix = " · " + entry.modelData.employeeName
                            return label.endsWith(suffix) ? label.slice(0, -suffix.length) : label
                        }
                        textFormat: Text.PlainText
                        elide: Text.ElideMiddle
                        color: Design.Theme.secondary
                        font.pixelSize: Design.Theme.captionSize
                    }
                }
                Design.InterfaceLabel {
                    visible: entry.width >= 380 || (root.compact && !root.distinguish && entry.width >= 208)
                    text: entry.actionLabel
                    font.pixelSize: Design.Theme.captionSize
                    color: entry.hovered ? Design.Theme.accent : Design.Theme.secondary
                }
                Design.Icon { visible: !root.compact; name: "right"; implicitWidth: 16; implicitHeight: 16; color: Design.Theme.secondary }
            }
            ToolTip.visible: hovered && (!root.compact || root.distinguish)
            ToolTip.delay: 650
            ToolTip.text: modelData.label
        }
    }
}
