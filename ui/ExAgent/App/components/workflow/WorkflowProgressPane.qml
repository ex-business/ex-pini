pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id: root
    property var records: []
    property bool compact: false
    property string approvalHint: ""
    property string selectedId: ""
    signal recordRequested(var record)
    // 审批未放行或验收退回时，执行已结束也不能计作通过。
    function done(r) {
        return (r.state === 4 || r.gate === 3) && !r.attention && !r.failed
    }
    readonly property int completed: records.filter(r => done(r)).length
    spacing: 10
    RowLayout {
        Layout.fillWidth: true
        Design.InterfaceLabel {
            text: Design.UiText.get("流程进度")
            font.pixelSize: Design.Theme.bodySize
            font.weight: Font.Medium
            color: Design.Theme.text
            Layout.fillWidth: true
        }
        Design.InterfaceLabel {
            text: root.completed + " / " + root.records.length
            color: Design.Theme.secondary
            font.pixelSize: Design.Theme.captionSize
        }
    }
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: 3
        radius: 1.5
        color: Design.Theme.border
        Rectangle {
            height: parent.height
            radius: parent.radius
            color: Design.Theme.accent
            width: parent.width * root.completed / Math.max(1, root.records.length)
        }
    }
    Design.InterfaceLabel {
        visible: text.length > 0 && root.records.some(r => !!r.attention)
        text: root.approvalHint
        font.pixelSize: Design.Theme.captionSize
        color: Design.Theme.secondary
        Layout.fillWidth: true
        wrapMode: Text.Wrap
    }
    // 窄栏仅占一行选择区。阶段与任务同时展示，避免两个开发节点无法区分。
    Design.DialogSelect {
        id: stepPicker
        visible: root.compact && root.records.length > 0
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Accessible.name: Design.UiText.get("流程进度")
        model: root.records.map(r => [r.stepLabel || r.title, Design.UiText.get(r.status || ""), r.jobTitle || ""].filter(Boolean).join(" · "))
        currentIndex: list.selectedIndex
        // 数据重载时 ComboBox 会把索引归零，重新绑定到实际阅读中的节点。
        onModelChanged: Qt.callLater(() => { stepPicker.currentIndex = Qt.binding(() => list.selectedIndex) })
        onActivated: index => {
            const record = root.records[index]
            if (record) root.recordRequested(record)
            // 放行入口只打开确认框，不切换当前阅读的节点。
            currentIndex = Qt.binding(() => list.selectedIndex)
        }
    }
    ListView {
        id: list
        visible: !root.compact
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        reuseItems: true
        spacing: 2
        model: root.records
        readonly property int selectedIndex: root.records.findIndex(r => r.id === root.selectedId)
        function reveal() {
            if (selectedIndex >= 0 && selectedIndex < count)
                positionViewAtIndex(selectedIndex, ListView.Contain)
        }
        onSelectedIndexChanged: Qt.callLater(reveal)
        onHeightChanged: Qt.callLater(reveal)
        ScrollBar.vertical: ScrollBar {}
        delegate: Column {
            id: entry
            required property var modelData
            required property int index
            readonly property bool selected: root.selectedId === modelData.id
            readonly property bool done: root.done(modelData)
            readonly property color ink: modelData.failed ? Design.Theme.danger
                : modelData.attention ? Design.Theme.warning
                : modelData.running ? Design.Theme.accent : Design.Theme.secondary
            width: list.width
            Design.InterfaceLabel {
                visible: !!entry.modelData.groupTitle
                width: parent.width
                leftPadding: 8
                rightPadding: 8
                topPadding: 12
                bottomPadding: 6
                textFormat: Text.PlainText
                text: entry.modelData.groupTitle || ""
                color: Design.Theme.secondary
                font.pixelSize: Design.Theme.captionSize
                font.weight: Font.Medium
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
            AbstractButton {
                id: row
                width: parent.width
                implicitHeight: 54
                padding: 8
                text: entry.modelData.stepLabel || entry.modelData.title
                Accessible.name: entry.modelData.title + " · " + (entry.modelData.employee || "") + " · " + status.text
                hoverEnabled: true
                ToolTip.text: entry.modelData.title
                ToolTip.visible: hovered && (entry.modelData.title !== text || caption.truncated)
                ToolTip.delay: 600
                onClicked: root.recordRequested(entry.modelData)
                background: Rectangle {
                    radius: Design.Theme.controlRadius
                    color: entry.selected ? Design.Theme.selected : row.hovered ? Design.Theme.hover : "transparent"
                    border.color: row.visualFocus ? Design.Theme.accent : "transparent"
                }
                contentItem: RowLayout {
                    spacing: 8
                    Item {
                        Layout.preferredWidth: 16
                        Layout.preferredHeight: 16
                        Design.Icon {
                            anchors.fill: parent
                            visible: entry.done || !!entry.modelData.attention
                            name: entry.done ? "check" : "approval"
                            color: entry.ink
                        }
                        Rectangle {
                            anchors.centerIn: parent
                            visible: !entry.done && !entry.modelData.attention
                            width: 10; height: 10; radius: 5
                            color: entry.modelData.running || entry.modelData.failed ? entry.ink : "transparent"
                            border.color: entry.ink
                        }
                    }
                    ColumnLayout {
                        spacing: 3
                        Layout.fillWidth: true
                        Design.InterfaceLabel {
                            id: caption
                            Layout.fillWidth: true
                            text: row.text
                            textFormat: Text.PlainText
                            font.pixelSize: Design.Theme.bodySize
                            font.weight: entry.selected ? Font.Medium : Font.Normal
                            color: Design.Theme.text
                            elide: Text.ElideRight
                        }
                        Design.InterfaceLabel {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: entry.modelData.employee || ""
                            color: Design.Theme.secondary
                            font.pixelSize: Design.Theme.captionSize
                            elide: Text.ElideRight
                        }
                    }
                    Design.InterfaceLabel {
                        id: status
                        Layout.maximumWidth: row.width * 0.4
                        text: Design.UiText.get(entry.modelData.status || "")
                        color: entry.ink
                        font.pixelSize: Design.Theme.captionSize
                        elide: Text.ElideRight
                    }
                }
            }
        }
    }
}
