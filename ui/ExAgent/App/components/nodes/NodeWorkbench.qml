pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
ColumnLayout {
    id:root
    required property var controller
    property string projectTitle:""
    property string versionName:""
    property string releaseId:""
    property string taskId:""
    property var attempts:[]
    property var details:({})
    // 首次进入有成果的节点先读文档。在途任务直接展示本轮消息，手动选页后不随刷新跳回。
    property int chosenSection: -1
    readonly property int section: chosenSection >= 0 ? chosenSection
        : details.document?.id ? 0 : details.conversation?.items?.length || record.run || [2,3].includes(record.state) ? 3 : 0
    property real viewportHeight:800
    property bool embedded: false
    readonly property var record:details.task || ({})
    signal attemptRequested(string task)
    signal employeeRequested(string member,string project,string task)
    signal backRequested()
    signal executionRequested(string workflow,string task)
    function refresh(){if(!visible || !taskId)return;const next=controller.teamRuntime.projectNodeDetails(releaseId,taskId);if(JSON.stringify(details)!==JSON.stringify(next))details=next}
    function resetNode() {
        chosenSection = -1
        details = ({})
        Qt.callLater(refresh)
    }
    onTaskIdChanged: resetNode()
    onReleaseIdChanged: resetNode()
    onVisibleChanged: { if (visible) Qt.callLater(refresh); else details = ({}) }
    Connections {target:root.controller.teamRuntime;function onChanged(){if(root.visible)Qt.callLater(root.refresh)}}
    Timer {interval:2000;repeat:true;running:root.visible && !!root.taskId;onTriggered:root.refresh()}
    spacing:10
    Design.WindowHeadingRow {
        visible: !root.embedded
        Layout.fillWidth:true
        Design.DialogAction {quiet:true;text:Design.UiText.get("返回版本看板");onClicked:root.backRequested()}
        Label {Layout.fillWidth:true;text:root.projectTitle+" / "+root.versionName;textFormat:Text.PlainText;elide:Text.ElideMiddle;color:Design.Theme.muted;font.pixelSize:Design.Theme.captionSize}
        Design.DialogSelect {visible:root.attempts.length>1;Layout.preferredWidth:260;model:root.attempts;textRole:"label";valueRole:"id";currentIndex:root.attempts.findIndex(t=>t.id===root.taskId);Accessible.name:Design.UiText.get("执行轮次");onActivated:index=>root.attemptRequested(root.attempts[index].id)}
    }
    RowLayout {
        Layout.fillWidth:true
        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 2
            Label {
                Layout.fillWidth: true
                text: root.record.jobTitle || Design.UiText.get(root.record.stepTitle || root.record.title || "")
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Design.Theme.text
                font.pixelSize: Design.Theme.pageTitleSize
                font.weight: Font.Medium
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Label {
                    visible: !!root.record.jobTitle
                    Layout.minimumWidth: 0
                    Layout.maximumWidth: 124
                    text: Design.UiText.get(root.record.stepTitle || "")
                    textFormat: Text.PlainText
                    font.pixelSize: Design.Theme.captionSize
                    color: Design.Theme.secondary
                    elide: Text.ElideRight
                }
                Design.DialogAction {Layout.minimumWidth: 42;Layout.maximumWidth: 164;leftPadding:4;rightPadding:4;quiet:true;text:root.record.member || root.record.role || Design.UiText.get("未分配");enabled:!!root.record.memberId;onClicked:root.employeeRequested(root.record.memberId,root.record.project,root.taskId)}
                Label {Layout.minimumWidth: 40;elide: Text.ElideRight;text:Design.UiText.get(root.record.approval?"待审批":root.record.verification===3?"验证证据不足":root.record.rework===1?"需返工":["待开始","排队中","正在启动","执行中","已完成","失败","已取消","结果待核对","已阻塞"][root.record.state] || "");color:root.record.rework===1 || [5,7,8].includes(root.record.state)?Design.Theme.danger:root.record.approval?Design.Theme.warning:[2,3].includes(root.record.state)?Design.Theme.accent:Design.Theme.secondary}
            }
        }
        Design.DialogAction {text:Design.UiText.get(root.record.approval?"处理审批":"查看执行");primary:root.record.approval===1;onClicked:root.executionRequested(root.record.workflow,root.taskId)}
    }
    Flow {
        Layout.fillWidth:true; spacing:8; Layout.bottomMargin:-10
        Repeater {model:["文档","文件","讨论","执行记录"]
            delegate:Design.WorkbenchTab {required property int index;required property string modelData;text:Design.UiText.get(modelData);checked:root.section===index;onClicked:root.chosenSection=index}
        }
    }
    Rectangle {Layout.fillWidth:true;implicitHeight:1;color:Design.Theme.border}
    Label {visible:!!root.details.error;Layout.fillWidth:true;text:Design.UiText.error(root.details.error || "");color:Design.Theme.warning}
    Item {
        Layout.fillWidth:true;Layout.preferredHeight:Math.max(360,root.viewportHeight-(root.embedded ? 140 : 190))
        Design.NodeDocumentReader {anchors.fill:parent;inlineHeader:root.embedded;showFiles:false;visible:root.section===0 && !!root.details.document?.id;controller:root.controller;releaseId:root.releaseId;taskId:root.taskId;document:root.details.document || ({});versions:root.details.document?.versions || [];onVersionRequested:task=>root.attemptRequested(task);canQuote:!!root.details.session && !!root.details.document?.canQuote && root.controller.projects.writable;onQuoteRequested:(reference,task,digest)=>{const current=root.controller.teamRuntime.employeeTaskDetails(root.record.memberId,task,"");if(current.error || !current.document?.canQuote || current.document?.digest!==digest || !current.session)return;root.controller.selectSession(current.session);if(root.controller.currentSessionId===current.session)root.controller.draft=root.controller.draft+(root.controller.draft.length?"\n\n":"")+reference};onRefreshRequested:root.refresh();onExecutionRequested:root.executionRequested(root.record.workflow,root.taskId)}
        Design.WorkbenchEmptyState {
            visible: root.section === 0 && !root.details.document?.id && !!root.record.id
            anchors.top: parent.top
            anchors.topMargin: 16
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(420, parent.width)
            iconName: "file"
            heading: Design.UiText.get("尚无文档")
            description: Design.UiText.get(root.record.wait || "成果尚未生成，可查看讨论与执行记录。")
            actionText: root.record.run || root.details.conversation?.items?.length ? Design.UiText.get("查看执行记录") : ""
            onActionRequested: root.chosenSection = 3
        }
        Design.NodeFilesPane {anchors.fill:parent;visible:root.section===1;controller:root.controller;taskId:root.taskId;files:root.details.files || []}
        Design.NodeDiscussionPane {
            id: discussion
            compact: root.embedded
            anchors.fill: parent
            visible: root.section === 2 || root.section === 3
            controller: root.controller
            details: root.details
            section: root.section === 3 ? 1 : 0
            releaseId: root.releaseId
            taskId: root.taskId
            onReloadRequested: {
                // 重新核对授权；即使首页内容未变也允许从分页错误恢复。
                root.refresh()
                discussion.reload()
            }
            onExecutionRequested: {
                root.refresh()
                if (root.details.session) root.controller.selectSession(root.details.session)
            }
        }
    }
}
