pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "ProjectTaskPresentation.js" as Tasks
ColumnLayout {
    id: board
    required property var controller
    property string selectedId: ""
    property string selectedCardId: ""
    property real viewportHeight: 800
    readonly property var focusedCard: cards.find(t => t.id === selectedCardId && t.gate === 0) || cards.find(t => t.attention && t.gate === 0) ||
        cards.find(t => t.running && t.gate === 0) || cards.find(t => t.failed && t.gate === 0) ||
        cards.find(t => t.state === 1 && t.gate === 0) || cards.slice().reverse().find(t => t.state === 4 && t.gate === 0) ||
        cards.find(t => t.gate === 0) || ({})
    signal employeeRequested(string member, string project, string task)
    property var rows: []
    property var options: []
    readonly property var selected: rows.find(r => r.id===selectedId) || ({})
    // 版本面板只在项目真正变化时重新索引需求，会话切换不改变项目范围。
    readonly property string boardProject: controller.currentProjectId
    readonly property var requirements: Tasks.requirements(controller.teamRuntime?.data || {}, boardProject)
    readonly property var taskStates:["待开始","排队中","正在启动","执行中","已完成","失败","已取消","结果待核对","已阻塞"]
    readonly property var cards: {
        const value=(selected.tasks || []).filter(t => t.current===1).map(t => Object.assign({},t,{
            stepLabel: t.jobOrder !== undefined || !t.jobTitle ? Design.UiText.get(t.stepTitle || t.title) : t.title,
            employee:t.member || t.role || Design.UiText.get("未分配"),
            status:t.approval?"待审批":t.verification===3?"验证证据不足":t.rework===1?"需返工":selected.phase===9 && t.state!==2 && t.state!==3 && t.state!==4?"已暂停":board.taskStates[t.state],
            attention:t.approval?1:0,failed:t.verification===3 || t.rework===1 || [5,7,8].includes(t.state)?1:0,running:[2,3].includes(t.state)?1:0,gate:0
        }))
        for(const gate of selected.gates || [])value.push(Object.assign({},gate,{id:"gate:"+gate.requirement+":"+gate.phase,employee:Design.UiText.get("你"),status:"待审批",attention:1,gate:1}))
        for(const ref of selected.requirements || [])if(!ref.flow)value.push({id:"setup:"+ref.id,title:ref.name,employee:Design.UiText.get("未分配"),status:"待配置",phase:1,gate:1,requirement:ref.id,revision:ref.revision})
        if(selected.canDeliver===1 && selected.state===1)value.push({id:"release:"+selected.id,title:Design.UiText.get("版本验收"),employee:Design.UiText.get("你"),status:"待审批",phase:6,attention:1,gate:2})
        if(selected.state===2)value.push({id:"delivered:"+selected.id,title:Design.UiText.get("版本已交付"),employee:Design.UiText.get("你"),status:"已完成",phase:6,gate:3})
        return Tasks.progressRows(value)
    }
    readonly property int approvalCount: cards.filter(t => t.attention===1).length
    signal requirementRequested(string requirement,int revision)
    signal executionRequested(string workflow,string task)
    signal requirementsRequested()
    spacing:14
    function refresh() {
        if(!visible || !controller.teamRuntime)return
        const next=controller.teamRuntime.projectVersionBoard(controller.currentProjectId)
        if(JSON.stringify(next)!==JSON.stringify(rows))rows=next
        const choices=next.slice().sort((a,b) => b.createdAt.localeCompare(a.createdAt)).map(r => ({id:r.id,name:r.name}))
        if(JSON.stringify(choices)!==JSON.stringify(options))options=choices
        if(!rows.some(r => r.id===selectedId)) {
            const current=next.filter(r => r.state===1).sort((a,b) => b.createdAt.localeCompare(a.createdAt))[0]
            selectedId=current?.id || choices[0]?.id || ""
        }
    }
    signal nodeRequested(string release,var record)
    function openCard(record) {
        if(record.gate===0)selectedCardId=record.id
        else {inspect.taskId=record.id;inspect.open()}
    }
    function openExecution(record) {
        inspect.close();approvals.close()
        if(record.gate===1)requirementRequested(record.requirement,record.revision)
        else if(record.gate===2){deliver.target=selected;deliver.open()}
        else if(record.workflow)executionRequested(record.workflow,record.id)
    }
    onVisibleChanged:if(visible)refresh()
    onSelectedIdChanged:{inspect.close();historyReader.close();approvals.close();menu.close();deliver.close();board.selectedCardId=""}
    Connections {
        target:board.controller
        function onWorkspaceChanged(){board.selectedId="";editor.close();board.refresh()}
    }
    Connections {target:board.controller.teamRuntime;function onChanged(){board.refresh()}}
    Timer {interval:1000;repeat:true;running:board.visible;onTriggered:board.refresh()}
    Component.onCompleted:refresh()
    Design.ProjectVersionDialog {id:editor;runtime:board.controller.teamRuntime;project:board.controller.currentProjectId;requirements:board.requirements;onSaved:id => {board.refresh();board.selectedId=id}}
    Design.ProjectNodeDocument {
        id: historyReader
        controller: board.controller
        onExecutionRequested: task => {
            // 历史轮次不在当前进度中，必须按版本内真实任务 ID 返回对应节点。
            const record = (board.selected.tasks || []).find(t => t.id === task)
            if (!record || historyReader.releaseId !== board.selectedId) return
            if (record.current === 1) board.openExecution(record)
            else board.nodeRequested(board.selectedId, record)
        }
    }
    Design.WorkbenchConfirmDialog {
        id:deliver;property var target:({})
        title:Design.UiText.get("确认版本交付")
        message:Design.UiText.get("仅标记此版本已交付，不提交 Git、不发布文件、不重新执行任务。所有需求必须已通过原流程验收。")
        primaryText:Design.UiText.get("标记已交付")
        onPrimaryRequested:{const r=target;const id=board.controller.teamRuntime.saveProjectVersion({id:r.id,project:r.project,revision:r.revision,name:r.name,goal:r.goal,state:2,requirements:r.requirements.map(v => ({id:v.id,revision:v.revision}))});if(id){close();board.refresh()}else{detail=board.controller.teamRuntime.versionError;detailIsError=true}}
    }
    Design.ContextMenu {
        id:menu
        Design.ContextMenuItem {text:Design.UiText.get("新建版本");enabled:!!board.controller.teamRuntime && board.controller.teamRuntime.writable;onTriggered:editor.begin({})}
        Design.ContextMenuItem {text:Design.UiText.get("编辑版本");visible:board.selected.state===0;onTriggered:editor.begin(board.selected)}
        Design.ContextMenuItem {text:Design.UiText.get("项目需求");onTriggered:board.requirementsRequested()}
    }
    RowLayout {
        Layout.fillWidth:true;spacing:10
        Design.DialogSelect {
            Layout.fillWidth:true;Layout.maximumWidth:300
            model:board.options;textRole:"name";valueRole:"id"
            currentIndex:board.options.findIndex(r => r.id===board.selectedId)
            Accessible.name:Design.UiText.get("选择交付版本")
            onActivated:index => board.selectedId=board.options[index].id
        }
        Item {Layout.fillWidth:true}
        Design.DialogAction {visible:board.approvalCount>0;text:Design.UiText.format("待审批 %1",[board.approvalCount]);onClicked:approvals.open()}
        Design.IconButton {id:more;iconName:"dots";tooltip:Design.UiText.get("版本操作");onClicked:menu.popup(more,0,more.height)}
    }
    Design.WorkbenchEmptyState {
        visible:!board.rows.length;Layout.fillWidth:true;iconName:"branch"
        heading:Design.UiText.get("为项目创建第一个交付版本")
        description:Design.UiText.get("选择需求，创建本次交付版本。")
        actionText:Design.UiText.get(board.requirements.length?"新建版本":"查看项目需求")
        onActionRequested:board.requirements.length?editor.begin({}):board.requirementsRequested()
    }
    GridLayout {
        visible: !!board.selected.id
        Layout.fillWidth: true
        columns: width < 820 ? 1 : 2
        columnSpacing: 18; rowSpacing: 14
        Design.WorkflowProgressPane {
            Layout.preferredWidth: parent.columns === 1 ? parent.width : 280
            Layout.minimumWidth: 200
            Layout.maximumWidth: parent.columns === 1 ? parent.width : 320
            Layout.fillWidth: parent.columns === 1
            compact: parent.columns === 1
            Layout.preferredHeight: compact ? implicitHeight : Math.max(400, board.viewportHeight - 170)
            Layout.alignment: Qt.AlignTop
            records: board.cards
            selectedId: board.focusedCard.id || ""
            onRecordRequested: record => board.openCard(record)
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.alignment: Qt.AlignTop
            Design.NodeWorkbench {
                Layout.fillWidth: true
                visible: !!board.focusedCard.id
                embedded: true
                controller: board.controller
                releaseId: board.selectedId
                taskId: board.focusedCard.id || ""
                viewportHeight: board.viewportHeight - (board.width < 820 ? 205 : 120)
                // 历史文档使用独立阅读器，关闭后仍保留当前任务和页签。
                onAttemptRequested: task => {
                    if (task && task !== taskId) historyReader.present(board.selectedId, task)
                }
                onEmployeeRequested: (member,project,task) => board.employeeRequested(member,project,task)
                onExecutionRequested: (workflow,task) => board.executionRequested(workflow,task)
            }
            Design.InterfaceLabel { visible: !board.focusedCard.id; text: Design.UiText.get("选择节点查看文档、文件和 AI 讨论。"); color: Design.Theme.secondary; Layout.fillWidth: true; wrapMode: Text.Wrap }
        }
    }
    Design.InterfaceLabel {visible:!!board.controller.teamRuntime?.versionError;Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.error(board.controller.teamRuntime?.versionError || "");color:Design.Theme.warning}
    Design.WorkbenchDialog {
        id:inspect;property string taskId:""
        readonly property var record:board.cards.find(t => t.id===taskId) || ({})
        title:Design.UiText.get("任务详情");sizeClass:Design.WorkbenchDialog.Wide;anchors.centerIn:Overlay.overlay
        contentItem:ColumnLayout {
            spacing:14
            Design.InterfaceLabel {Layout.fillWidth:true;text:inspect.record.title || "";textFormat:Text.PlainText;wrapMode:Text.Wrap;color:Design.Theme.text;font.bold:true}
            Design.InterfaceLabel {Layout.fillWidth:true;text:(inspect.record.employee || "")+" · "+Design.UiText.get(inspect.record.status || "");textFormat:Text.PlainText;wrapMode:Text.Wrap;color:Design.Theme.secondary}
            Design.InterfaceLabel {visible:!!inspect.record.model;Layout.fillWidth:true;text:inspect.record.model || "";textFormat:Text.PlainText;color:Design.Theme.muted}
            Design.InterfaceLabel {visible:!!inspect.record.wait;Layout.fillWidth:true;text:Design.UiText.get(inspect.record.wait || "");wrapMode:Text.Wrap;color:Design.Theme.warning}
            Design.DialogAction {visible:inspect.record.document===1;text:Design.UiText.get("阅读节点文档");onClicked:{const id=inspect.record.id;inspect.close();historyReader.present(board.selectedId,id)}}
            Design.DialogAction {visible:inspect.record.gate!==3;text:Design.UiText.get(inspect.record.attention?"处理审批":inspect.record.gate===1?"配置需求流程":"查看执行");onClicked:board.openExecution(inspect.record)}
            Item {Layout.fillHeight:true}
        }
        footer:Design.WorkbenchDialogActions {primaryText:Design.UiText.get("完成");onPrimaryRequested:inspect.close();onCancelled:inspect.close()}
    }
    Design.WorkbenchDialog {
        id:approvals;title:Design.UiText.get("待审批");sizeClass:Design.WorkbenchDialog.Wide;anchors.centerIn:Overlay.overlay
        contentItem:ScrollView {
            id:approvalBody;clip:true;contentWidth:availableWidth
            ColumnLayout {
                width:approvalBody.availableWidth;spacing:10
                Repeater {
                    model:board.cards.filter(t => t.attention===1)
                    delegate:Design.DialogAction {required property var modelData;Layout.fillWidth:true;text:modelData.title;onClicked:board.openExecution(modelData)}
                }
                Design.InterfaceLabel {visible:board.approvalCount===0;text:Design.UiText.get("暂无待审批项");color:Design.Theme.secondary}
            }
        }
        footer:Design.WorkbenchDialogActions {primaryText:Design.UiText.get("完成");onPrimaryRequested:approvals.close();onCancelled:approvals.close()}
    }
}
