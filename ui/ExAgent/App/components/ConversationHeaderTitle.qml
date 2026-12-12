pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 归属、标题和工具共享同一基线，业务面板只提供自己的操作。
Pane {
    id: root
    required property string title
    property string subtitle: ""
    property bool linked: false
    property string backLabel: ""
    property alias actions: buttons.data
    signal backRequested()
    implicitHeight: 72
    padding: 16
    verticalPadding: 12
    background: Rectangle {
        color: Design.Theme.background
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Design.Theme.border }
    }
    contentItem: RowLayout {
        spacing: 12
        Design.IconButton { visible: !!root.backLabel; iconName: "back"; tooltip: root.backLabel; onClicked: root.backRequested() }
        ColumnLayout {
            Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 4
            Label {
                Layout.fillWidth: true; visible: !!root.subtitle
                text: root.subtitle; textFormat: Text.PlainText; elide: Text.ElideRight
                font.pixelSize: 12; lineHeightMode: Text.FixedHeight; lineHeight: 18
                color: root.linked ? Design.Theme.accent : Design.Theme.secondary
            }
            Label {
                Layout.fillWidth: true
                text: root.title; textFormat: Text.PlainText; elide: Text.ElideRight
                font.pixelSize: 18; lineHeightMode: Text.FixedHeight; lineHeight: 26
                font.weight: Font.Medium; color: Design.Theme.text
            }
        }
        RowLayout { id: buttons; spacing: 8 }
    }
}
