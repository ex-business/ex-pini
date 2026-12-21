pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ExAgent.App as Design

// 归属、标题和工具共享同一基线，业务面板只提供自己的操作。
Design.WindowHeadingRow {
    id: root
    required property string title
    property string subtitle: ""
    property Component breadcrumb: null
    property bool linked: false
    property string backLabel: ""
    property alias actions: buttons.data
    signal backRequested()
    spacing: 6
    Design.IconButton { visible: !!root.backLabel; iconName: "back"; tooltip: root.backLabel; onClicked: root.backRequested() }
    Design.InterfaceLabel {
        Layout.minimumWidth: 0
        Layout.maximumWidth: Math.max(0, root.lineWidth - buttons.implicitWidth - (root.backLabel ? 60 : 16) - path.Layout.preferredWidth)
        text: root.title; textFormat: Text.PlainText; elide: Text.ElideRight
        font.pixelSize: 14; font.weight: Font.Medium; color: Design.Theme.text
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
        Layout.maximumWidth: root.lineWidth * 0.25
        Layout.minimumWidth: 0
        visible: !root.breadcrumb && root.lineWidth >= 620 && !!root.subtitle
        text: root.subtitle; textFormat: Text.PlainText; elide: Text.ElideRight
        font.pixelSize: 12; color: root.linked ? Design.Theme.accent : Design.Theme.secondary
    }
    Item { Layout.fillWidth: true; Layout.minimumWidth: 0 }
    RowLayout { id: buttons; spacing: 4 }
}
