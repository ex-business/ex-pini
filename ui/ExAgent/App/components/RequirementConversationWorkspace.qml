pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

Control {
    id:root
    required property ChatController controller
    property string requirementId:""
    property string projectId:""
    readonly property var runtime:controller.teamRuntime
    readonly property bool selecting:conversation.selecting
    readonly property var record:(runtime.data.requirements || []).find(r=>r.id===requirementId && r.project===projectId) || ({})
    readonly property var version:record.versions?.[record.versions.length-1] || ({})
    readonly property var relatedTasks:(runtime.data.projectTasks || []).filter(t=>t.project===projectId && t.requirement===requirementId)
    // 新需求确认后升级同一会话归属，页面同步引用正式需求，不复制历史或丢失草稿。
    function restoreRequirement(){
        if(!requirementId && conversation.sessionId){const id=runtime.configurationRequirement(conversation.sessionId);if(id)conversation.preserveIdentity(()=>{root.requirementId=id})}
    }
    Connections {target:root.runtime;function onChanged(){Qt.callLater(root.restoreRequirement)}}
    signal executionRequested(string project,string workflow)
    signal detailsRequested(string project,string requirement)
    signal backRequested()
    signal workspaceRequested()
    signal fileRequested(string path)
    signal imageRequested(var image)
    signal approvalRequested()
    background:Rectangle {color:Design.Theme.background}
    contentItem:ColumnLayout {
        spacing:0
        Pane {
            Layout.fillWidth:true;implicitHeight:72;padding:16
            background:Rectangle {color:Design.Theme.background;Rectangle {anchors.bottom:parent.bottom;width:parent.width;height:1;color:Design.Theme.border}}
            contentItem:RowLayout {
                spacing:12
                Design.IconButton {iconName:"back";tooltip:Design.UiText.get("返回项目工作台");onClicked:root.backRequested()}
                ColumnLayout {Layout.fillWidth:true;Layout.minimumWidth:0;spacing:4
                    Label {Layout.fillWidth:true;text:root.version.name || Design.UiText.get("需求");color:Design.Theme.secondary;font.pixelSize:12;elide:Text.ElideRight;textFormat:Text.PlainText}
                    Label {text:Design.UiText.get("需求与计划");color:Design.Theme.text;font.pixelSize:18;font.weight:Font.DemiBold}
                }
                Design.IconButton {id:actions;iconName:"dots";tooltip:Design.UiText.get("需求操作");onClicked:requirementMenu.popup(actions,0,actions.height)}
                Design.DialogAction {visible:root.width>=700;text:Design.UiText.get("查看工作区");enabled:!!conversation.sessionId;onClicked:root.workspaceRequested()}
            }
        }
        RowLayout {
            Layout.fillWidth:true;Layout.fillHeight:true;spacing:0
            Design.ConfigurationConversationPane {
                id:conversation
                Layout.fillWidth:true;Layout.fillHeight:true;Layout.margins:24
                controller:root.controller;kind:root.requirementId?3:4;ownerId:root.requirementId || root.projectId;projectId:root.projectId
                onFileRequested:path=>root.fileRequested(path)
                onImageRequested:image=>root.imageRequested(image)
                onApprovalRequested:root.approvalRequested()
            }
            Rectangle {visible:root.width>=1000;Layout.fillHeight:true;implicitWidth:1;color:Design.Theme.border}
            Pane {
                visible:root.width>=1000;Layout.preferredWidth:264;Layout.fillHeight:true;padding:16
                background:Rectangle {color:Design.Theme.sidebar}
                contentItem:ColumnLayout {
                    spacing:16
                    Label {text:Design.UiText.get("关联会话");color:Design.Theme.text;font.pixelSize:12;font.weight:Font.Medium}
                    Label {Layout.fillWidth:true;text:root.version.name || "";textFormat:Text.PlainText;wrapMode:Text.Wrap;color:Design.Theme.text}
                    Label {visible:!!root.record.id;text:"v"+(root.version.revision || 1);color:Design.Theme.secondary;font.pixelSize:12}
                    Label {Layout.fillWidth:true;text:Design.UiText.get(root.record.id?"需求文档、审核与任务仍保留原版本归属；在会话中讨论，确认后进入实施。":"需求明确后，审核、任务与验收会话会在这里关联。");wrapMode:Text.Wrap;color:Design.Theme.secondary;font.pixelSize:12}
                    ScrollView {
                        id:relatedList;Layout.fillWidth:true;Layout.fillHeight:true;contentWidth:availableWidth;clip:true
                        ColumnLayout {width:relatedList.availableWidth;spacing:12
                            Repeater {model:root.relatedTasks
                                delegate:Design.DialogAction {
                                    required property var modelData
                                    Layout.fillWidth:true;quiet:true;text:modelData.name
                                    enabled:!!modelData.current
                                    onClicked:root.executionRequested(root.projectId,modelData.current)
                                }
                            }
                            Label {visible:!root.relatedTasks.length;Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get("尚无关联任务");color:Design.Theme.secondary;font.pixelSize:12}
                        }
                    }
                    Design.DialogAction {Layout.fillWidth:true;text:Design.UiText.get("需求文档与任务");enabled:!!root.record.id;onClicked:root.detailsRequested(root.projectId,root.requirementId)}
                }
            }
        }
    }
    Design.ContextMenu {
        id:requirementMenu
        // 关联侧栏收起后仍能进入文档和工作区，窄窗口不能丢失专业入口。
        Design.ContextMenuItem {text:Design.UiText.get("需求文档与任务");enabled:!!root.record.id;onTriggered:root.detailsRequested(root.projectId,root.requirementId)}
        Design.ContextMenuItem {text:Design.UiText.get("查看工作区");enabled:!!conversation.sessionId;onTriggered:root.workspaceRequested()}
    }

}
