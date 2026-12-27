pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id: root
    property string heading
    property string description
    spacing: 8
    Design.InterfaceLabel {
        Layout.fillWidth: true; text: root.heading; textFormat: Text.PlainText
        font.pixelSize: Design.Theme.pageTitleSize; font.weight: Font.Medium; lineHeightMode: Text.FixedHeight; lineHeight: Design.Theme.pageTitleSize + 8; color: Design.Theme.text
        wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight
        HoverHandler { id: titleHover }
        ToolTip.visible: titleHover.hovered; ToolTip.text: root.heading; ToolTip.delay: 500
    }
    Design.InterfaceLabel { Layout.fillWidth: true; visible: !!root.description; text: root.description; textFormat: Text.PlainText; color: Design.Theme.secondary; wrapMode: Text.Wrap }
}
