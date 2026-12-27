pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 关联会话统一为标题与次要说明两行，保留长标题提示和键盘焦点。
ItemDelegate {
    id: root
    property string caption: ""
    property bool emphasized: false
    property bool staff: false
    implicitHeight: staff ? 72 : caption ? 64 : 40
    implicitWidth: 232
    leftPadding: 12; rightPadding: 12; topPadding: 10; bottomPadding: 10
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: text + (caption ? " · " + caption : "")
    ToolTip.visible: hovered && (heading.truncated || subtitle.truncated)
    ToolTip.text: "<span>" + (text + (caption ? "\n" + caption : "")).replace(/&/g, "&amp;")
                  .replace(/</g, "&lt;").replace(/\n/g, "<br>") + "</span>"
    ToolTip.delay: 500
    contentItem: ColumnLayout {
        spacing: 4
        // 分工中的身份和可跳转状态沿用会话标识，关联列表仍显示阶段标题。
        RowLayout {
            visible: root.staff
            Layout.fillWidth: true
            Design.EmployeeIdentity { Layout.fillWidth: true; Layout.minimumWidth: 0; name: root.text }
            Design.Icon { visible: root.enabled; name: "right" }
        }
        Design.InterfaceLabel { id: heading; visible: !root.staff; Layout.fillWidth: true; text: root.text; textFormat: Text.PlainText; font.pixelSize: Design.Theme.bodySize; font.weight: root.highlighted ? Font.Medium : Font.Normal; elide: Text.ElideRight; color: root.enabled ? Design.Theme.text : Design.Theme.secondary }
        Design.InterfaceLabel { id: subtitle; Layout.leftMargin: root.staff ? 32 : 0; Layout.fillWidth: true; visible: !!root.caption; text: root.caption; textFormat: Text.PlainText; font.pixelSize: Design.Theme.captionSize; elide: Text.ElideRight; color: root.emphasized || (root.staff && root.enabled) ? Design.Theme.accent : Design.Theme.secondary }
    }
    background: Rectangle {
        Design.HoverTint on color {}
        radius: Design.Theme.controlRadius
        color: root.down || root.highlighted ? Design.Theme.selected : root.enabled && root.hovered ? Design.Theme.hover : Qt.alpha(Design.Theme.hover, 0)
        border.color: root.visualFocus ? Design.Theme.accent : "transparent"
    }
}
