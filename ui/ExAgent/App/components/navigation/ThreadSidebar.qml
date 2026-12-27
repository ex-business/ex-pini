pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 同一员工可能有多个并行任务。每行按真实派发定位，不能按员工名找最近一条消息。
ColumnLayout {
    id: rail
    required property var workspace
    required property string taskId
    readonly property var delivery: workspace.deliverySummary
    signal projectsRequested()
    signal homeRequested(bool progress)
    signal stepRequested(string workflow, string task, bool acceptance)
    spacing: 6
    Design.SidebarNavigationItem {
        railStyle: true
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        iconName: "folder"
        text: rail.workspace.projectTitle
        onClicked: rail.projectsRequested()
    }
    Design.SidebarNavigationItem {
        railStyle: true
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.leftMargin: 20
        text: rail.workspace.version.name || Design.UiText.get("需求与计划")
        iconName: "chat"
        checked: !rail.taskId
        onClicked: rail.homeRequested(false)
    }
    RowLayout {
        Layout.fillWidth: true
        Layout.leftMargin: 8
        Layout.preferredHeight: 32
        spacing: 4
        Design.InterfaceLabel {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            elide: Text.ElideRight
            color: Design.Theme.railSecondary
            text: Design.UiText.get("团队成员")
            font.pixelSize: Design.Theme.captionSize
            font.weight: Font.Medium
        }
        // 待办只出现一次，沿用原进度入口，不因数量变化移动上方导航。
        AbstractButton {
            id: pendingAction
            visible: rail.delivery.actionCount > 0
            implicitWidth: label.implicitWidth + 12
            implicitHeight: 32
            hoverEnabled: true
            text: rail.delivery.actionCount + " " + Design.UiText.get("待处理")
            Accessible.name: Design.UiText.get("需要你处理") + " · " + rail.delivery.actionCount
            contentItem: Design.InterfaceLabel {
                id: label
                text: pendingAction.text
                font.pixelSize: Design.Theme.captionSize
                color: Design.Theme.railWarning
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
            }
            background: Rectangle {
                radius: Design.Theme.controlRadius
                color: pendingAction.hovered || pendingAction.visualFocus ? Design.Theme.railHover : "transparent"
            }
            onClicked: rail.homeRequested(true)
        }
    }
    ListView {
        id: people
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 0
        spacing: 2
        clip: true
        model: rail.delivery.batch.id ? rail.delivery.rows : rail.workspace.classicThreads
        ScrollBar.vertical: ScrollBar { width: 4 }
        delegate: ItemDelegate {
            id: person
            required property var modelData
            readonly property bool classic: !!modelData.workflow
            readonly property string employee: classic ? modelData.person : rail.delivery.name(modelData) || Design.UiText.get("数字员工")
            readonly property bool pending: rail.delivery.gates.length > 0 && rail.delivery.batch.deliveryTask === modelData.id
            readonly property string status: classic ? modelData.status : pending ? Design.UiText.get("待确认") : rail.delivery.status(modelData)
            readonly property string job: classic ? modelData.title : rail.delivery.taskLabel(modelData)
            width: people.width
            height: 56
            highlighted: rail.taskId === (classic ? modelData.task : modelData.id)
            padding: 6
            Accessible.role: Accessible.Button
            Accessible.name: [employee, job, status].join(" · ")
            ToolTip.visible: hovered && (employeeName.truncated || subtitle.truncated)
            ToolTip.text: Accessible.name.replace(/&/g, "&amp;").replace(/</g, "&lt;")
            background: Rectangle {
                radius: Design.Theme.controlRadius
                color: person.highlighted ? Design.Theme.railSelected :
                    person.hovered || person.visualFocus ? Design.Theme.railHover : "transparent"
            }
            contentItem: RowLayout {
                spacing: 9
                Design.ThreadAvatar {
                    employee: person.employee
                    Layout.alignment: Qt.AlignTop
                    waiting: person.pending
                    verified: person.modelData.state === 4 && !!person.modelData.treeState
                }
                ColumnLayout {
                    spacing: 4
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        Design.InterfaceLabel {
                            id: employeeName
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: person.employee
                            textFormat: Text.PlainText
                            font.pixelSize: Design.Theme.bodySize
                            font.weight: Font.Medium
                            color: person.highlighted ? Design.Theme.railSelectedText : Design.Theme.railText
                            elide: Text.ElideRight
                        }
                        Design.InterfaceLabel {
                            Layout.maximumWidth: Math.max(46, people.width * 0.41)
                            text: person.status
                            font.pixelSize: Design.Theme.captionSize
                            elide: Text.ElideRight
                            color: person.highlighted ? Design.Theme.railSelectedText : person.pending || person.modelData.signal || [5,7,8].includes(person.modelData.state)
                                ? Design.Theme.railWarning : [2,3].includes(person.modelData.state) ? Design.Theme.railFocus : Design.Theme.railSecondary
                        }
                    }
                    Design.InterfaceLabel {
                        id: subtitle
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: person.job
                        textFormat: Text.PlainText
                        font.pixelSize: Design.Theme.captionSize
                        color: person.highlighted ? Design.Theme.railSelectedText : Design.Theme.railSecondary
                        elide: Text.ElideRight
                    }
                }
            }
            onClicked: {
                if (classic) {
                    if (!highlighted) rail.stepRequested(modelData.workflow, modelData.task, modelData.acceptance)
                } else if (modelData.hasRun !== 1) rail.homeRequested(true)
                // 待确认属于交付状态，已有执行的员工行始终定位原任务，审批留在主会话。
                else if (!highlighted) rail.delivery.inspect(modelData.id, false)
            }
        }
        Design.InterfaceLabel {
            visible: !people.count
            width: people.width
            horizontalAlignment: Text.AlignHCenter
            text: Design.UiText.get("还没有员工加入")
            font.pixelSize: Design.Theme.captionSize
            color: Design.Theme.railSecondary
        }
    }
}
