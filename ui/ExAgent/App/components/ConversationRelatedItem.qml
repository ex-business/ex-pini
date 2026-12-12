pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 关联会话统一为标题与次要说明两行，保留长标题提示和键盘焦点。
ItemDelegate {
    id: root
    property string caption: ""
    implicitHeight: caption ? 64 : 40
    implicitWidth: 232
    leftPadding: 12; rightPadding: 12; topPadding: 10; bottomPadding: 10
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: text + (caption ? " · " + caption : "")
    ToolTip.visible: hovered && heading.truncated
    ToolTip.text: text
    ToolTip.delay: 500
    contentItem: ColumnLayout {
        spacing: 4
        Label { id: heading; Layout.fillWidth: true; text: root.text; textFormat: Text.PlainText; font.pixelSize: 13; font.weight: root.highlighted ? Font.Medium : Font.Normal; elide: Text.ElideRight; color: root.enabled ? Design.Theme.text : Design.Theme.secondary }
        Label { Layout.fillWidth: true; visible: !!root.caption; text: root.caption; textFormat: Text.PlainText; font.pixelSize: 12; elide: Text.ElideRight; color: Design.Theme.secondary }
    }
    background: Rectangle { radius: 6; color: root.highlighted ? Design.Theme.selected : root.hovered ? Design.Theme.hover : "transparent"; border.color: root.visualFocus ? Design.Theme.accent : "transparent" }
}
