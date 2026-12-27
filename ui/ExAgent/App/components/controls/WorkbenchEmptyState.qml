pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Item {
    id: root
    property string heading
    property string description
    property string iconName: "folder"
    property string actionText
    property bool actionEnabled: true
    signal actionRequested()
    implicitHeight: body.implicitHeight + 48
    property bool prominent: false
    ColumnLayout {
        id: body
        anchors.centerIn: parent; width: Math.max(0, Math.min(480, root.width - 32)); spacing: 12
        Design.Icon { Layout.alignment: Qt.AlignHCenter; name: root.iconName; color: root.prominent ? Design.Theme.accent : Design.Theme.secondary; implicitWidth: root.prominent ? 36 : 24; implicitHeight: implicitWidth }
        Design.InterfaceLabel { Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter; text: root.heading; textFormat: Text.PlainText; wrapMode: Text.Wrap; color: Design.Theme.text; font.weight: Font.Medium; font.pixelSize: root.prominent ? Design.Theme.pageTitleSize : Design.Theme.bodySize }
        Design.InterfaceLabel { Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter; visible: !!root.description; font.pixelSize: Design.Theme.bodySize; lineHeightMode: Text.FixedHeight; lineHeight: Design.Theme.bodyLineHeight; text: root.description; textFormat: Text.PlainText; wrapMode: Text.Wrap; color: Design.Theme.secondary }
        Design.DialogAction { Layout.alignment: Qt.AlignHCenter; Layout.topMargin: 4; primary: root.prominent; visible: !!root.actionText; text: root.actionText; enabled: root.actionEnabled; onClicked: root.actionRequested() }
    }
}
