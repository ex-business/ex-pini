pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id: root
    property var skills: []
    signal edited(var value)
    spacing: 6
    Label { text: Design.UiText.get("技能引用"); color: Design.Theme.secondary }
    Repeater {
        model: root.skills
        delegate: RowLayout {
            id: skillRow
            required property var modelData
            required property int index
            Layout.fillWidth: true
            Label { Layout.fillWidth: true; text: skillRow.modelData.id + " · " + skillRow.modelData.version; color: Design.Theme.text; elide: Text.ElideRight }
            Design.IconButton { iconName: "close"; tooltip: Design.UiText.get("移除技能引用"); onClicked: root.edited(root.skills.filter((_,i) => i !== skillRow.index)) }
        }
    }
    RowLayout {
        Layout.fillWidth: true
        Design.DialogInput { id: identifier; Layout.fillWidth: true; placeholderText: Design.UiText.get("技能标识") }
        Design.DialogInput { id: version; Layout.preferredWidth: 80; placeholderText: Design.UiText.get("版本") }
    }
    RowLayout {
        Layout.fillWidth: true
        Design.DialogInput { id: digest; Layout.fillWidth: true; placeholderText: Design.UiText.get("内容摘要") }
        Design.DialogAction {
            text: Design.UiText.get("添加引用")
            enabled: !!identifier.text.trim() && !!version.text.trim() && !!digest.text.trim() && root.skills.length < 128
            onClicked: {
                const next=root.skills.slice()
                next.push({id:identifier.text.trim(),version:version.text.trim(),digest:digest.text.trim()})
                root.edited(next); identifier.text="";version.text="";digest.text=""
            }
        }
    }
    Label { Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("职位技能由各职级共享；职级技能作为补充。引用不会授予工具权限。"); color: Design.Theme.muted }
}
