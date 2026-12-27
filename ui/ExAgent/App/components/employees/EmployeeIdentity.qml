pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 对应 Figma 的员工身份行：24px 头像、13px 姓名、12px 身份与职位。
RowLayout {
    id: root
    required property string name
    property bool user: false
    property bool inlineRole: false
    property string position: ""
    spacing: 8
    Rectangle {
        Layout.preferredWidth: 24
        Layout.preferredHeight: 24
        radius: 12
        color: Design.Theme.selected
        Design.DefaultAvatar { anchors.fill: parent; identity: root.name; personal: root.user }
    }
    Design.InterfaceLabel { visible: !root.user; text: "AI"; color: Design.Theme.accent; font.pixelSize: Design.Theme.captionSize }
    Design.InterfaceLabel {
        Layout.fillWidth: !root.inlineRole
        Layout.minimumWidth: 24
        text: root.name
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: Design.Theme.text
        font.pixelSize: Design.Theme.bodySize
        font.weight: Font.Medium
    }
    Design.InterfaceLabel {
        visible: !!root.position && root.position.trim() !== root.name.trim()
        Layout.maximumWidth: 84
        text: root.position
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: Design.Theme.secondary
        font.pixelSize: Design.Theme.captionSize
    }
    Item { visible: root.inlineRole; Layout.fillWidth: true }
}
