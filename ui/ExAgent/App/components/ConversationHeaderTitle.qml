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
    property Component breadcrumb: null
    property bool inlineSubtitle: false
    property bool linked: false
    property string backLabel: ""
    property alias actions: buttons.data
    signal backRequested()
    implicitHeight: inlineSubtitle ? 64 : 72
    horizontalPadding: width >= 600 ? 24 : 16
    verticalPadding: 12
    background: Rectangle {
        color: Design.Theme.background
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Design.Theme.divider }
    }
    contentItem: RowLayout {
        spacing: 12
        Design.IconButton { visible: !!root.backLabel; iconName: "back"; tooltip: root.backLabel; onClicked: root.backRequested() }
        RowLayout {
            visible: root.inlineSubtitle
            Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 16
            Design.InterfaceLabel {
                Layout.minimumWidth: 0
                text: root.title; textFormat: Text.PlainText; elide: Text.ElideRight
                font.pixelSize: 18; font.weight: Font.Medium; color: Design.Theme.text
            }
            Design.InterfaceLabel {
                Layout.maximumWidth: Math.max(0,root.width*0.28); elide: Text.ElideRight
                visible: root.width >= 620 && !!root.subtitle
                text: root.subtitle; font.pixelSize: 12; color: Design.Theme.secondary
                textFormat: Text.PlainText
            }
            Item { Layout.fillWidth: true }
        }
        ColumnLayout {
            visible: !root.inlineSubtitle
            Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 4
            // 选择归属时复用标题区，给右侧保留固定的操作位置。
            Loader {
                active: !!root.breadcrumb
                visible: active
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredHeight: 22
                sourceComponent: root.breadcrumb
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true; visible: !root.breadcrumb && !!root.subtitle
                text: root.subtitle; textFormat: Text.PlainText; elide: Text.ElideRight
                font.pixelSize: 12; lineHeightMode: Text.FixedHeight; lineHeight: 18
                color: root.linked ? Design.Theme.accent : Design.Theme.secondary
            }
            Design.InterfaceLabel {
                Layout.fillWidth: true
                text: root.title; textFormat: Text.PlainText; elide: Text.ElideRight
                font.pixelSize: 18; lineHeightMode: Text.FixedHeight; lineHeight: 26
                font.weight: Font.Medium; color: Design.Theme.text
            }
        }
        RowLayout { id: buttons; spacing: 8 }
    }
}
