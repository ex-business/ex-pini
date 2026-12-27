pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Rectangle {
    id: root
    required property var team
    signal configureRequested()
    signal projectRequested(string project)
    property bool showAllProjects: false
    onTeamChanged: showAllProjects = false
    implicitHeight: content.implicitHeight + 32
    color: Design.Theme.surface; border.color: Design.Theme.border; radius: Design.Theme.controlRadius
    ColumnLayout {
        id: content
        x: 16; y: 16; width: Math.max(0, root.width - 32); spacing: 12
        RowLayout {
            Layout.fillWidth: true; spacing: 12
            Design.Icon { name: "team"; color: Design.Theme.secondary; implicitWidth: 22; implicitHeight: 22 }
            ColumnLayout {
                Layout.fillWidth: true; spacing: 5
                Design.InterfaceLabel { Layout.fillWidth: true; text: root.team.name; textFormat: Text.PlainText; wrapMode: Text.Wrap; color: Design.Theme.text; font.pixelSize: Design.Theme.pageTitleSize; font.weight: Font.Medium }
                Design.InterfaceLabel { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.secondary; text: Design.UiText.format("%1 个职位 · %2 位成员", [root.team.positionCount, root.team.memberCount]) }
            }
            Design.DialogAction { text: Design.UiText.get("团队设置"); onClicked: root.configureRequested() }
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
        Design.InterfaceLabel { text: Design.UiText.get("关联项目") + " · " + root.team.projects.length; color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize }
        Design.InterfaceLabel { visible: !root.team.projects.length; text: Design.UiText.get("尚未关联项目，可在团队设置中配置。"); Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.muted }
        Flow {
            visible: root.team.projects.length > 0; Layout.fillWidth: true; spacing: 6
            Repeater {
                model: root.showAllProjects ? root.team.projects : root.team.projects.slice(0, 4)
                delegate: Design.DialogAction {
                    id: projectLink
                    required property var modelData
                    width: Math.min(implicitWidth, parent.width)
                    text: (modelData.available ? modelData.name : Design.UiText.get("项目不可用")) + (modelData.state === 1 ? "" : " · " + Design.UiText.get("未启用"))
                    enabled: modelData.available
                    ToolTip.visible: hovered
                    ToolTip.text: text
                    ToolTip.delay: 500
                    contentItem: Text { text: projectLink.caption; textFormat: Text.PlainText; font: projectLink.font; elide: Text.ElideRight; color: projectLink.enabled ? projectLink.palette.windowText : projectLink.palette.placeholderText; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter }
                    onClicked: root.projectRequested(modelData.id)
                }
            }
            Design.DialogAction { visible: root.team.projects.length > 4; text: root.showAllProjects ? Design.UiText.get("收起项目") : Design.UiText.format("其余 %1 个项目", [root.team.projects.length - 4]); quiet: true; onClicked: root.showAllProjects = !root.showAllProjects }
        }
    }
}
