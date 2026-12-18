pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Design.WorkbenchDialog {
    id: panel
    required property var controller
    signal sessionOpened()
    property var configuration: ({})
    readonly property var runtime: controller.teamRuntime
    readonly property var state: runtime ? runtime.data : ({})
    readonly property var bindings: state.bindings || []
    readonly property var bindingChoices: bindings.filter(b => b.state===1).map(b => ({id:b.id,name:bindingName(b)}))
    property int section: 0
    property var dependencies: []
    property string selectedTask: ""
    property string closingTask: ""
    Design.GraphRecoveryDialog {
        id: recovery
        runtime: panel.runtime
        onInspectRequested: (task, binding) => panel.openSession(binding)
    }
    title: Design.UiText.get("团队执行工作台")
    sizeClass: WorkbenchDialog.Wide
    modal: true
    anchors.centerIn: Overlay.overlay
    function bindingName(b) { const a=(configuration.assignments || []).find(a => a.id===b.assignment);const w=(controller.projects.rows || []).find(r => r.kind===2 && r.workspace===b.workspace);return (a?a.name:b.assignment.slice(0,8))+" · "+(w?w.title:b.workspace.slice(0,8)) }
    function stateName(s) { return Design.UiText.get(["待确认","排队中","正在派发","正在执行","已完成","失败","已取消","待核对","被阻止"][s] || "未知状态") }
    function openSession(bindingId) { const b=bindings.find(b => b.id===bindingId);if(b){controller.selectSession(b.session);close();sessionOpened()} }
    function act(id,operation) { if(runtime)runtime.action(id,operation) }
    onOpened: if(runtime)runtime.reload()
    Design.TeamReviewFeedback { id:reviewFeedback;runtime:panel.runtime }
    Design.WorkbenchConfirmDialog {
        id: uncertain
        title: Design.UiText.get("关闭待核对任务")
        message: Design.UiText.get("请先检查专属会话，确认执行已结束。关闭只解除调度阻塞，不会撤销文件修改，也不会重新执行。")
        primaryText: Design.UiText.get("已核对，关闭任务")
        onPrimaryRequested: { panel.act(panel.closingTask,3);close() }
    }
    contentItem: ScrollView {
        id: body;clip:true;contentWidth:availableWidth
        implicitHeight:Math.min(form.implicitHeight,panel.maximumBodyHeight)
        ColumnLayout {
            id:form;width:body.availableWidth;spacing:12
            Label { Layout.fillWidth:true;wrapMode:Text.Wrap;color:Design.Theme.secondary;text:Design.UiText.get("任职使用独立模型会话；任务确认后执行。原生工具沿用现有工作区沙箱，不代表操作系统级项目隔离。输入关闭后保留，可继续编辑。") }
            Label { visible:!panel.runtime || !panel.runtime.writable;Layout.fillWidth:true;wrapMode:Text.Wrap;color:Design.Theme.secondary;text:Design.UiText.get("当前为只读执行视图，请在持有项目写权限的主窗口操作。") }
            Flow { Layout.fillWidth:true;spacing:6
                Repeater { model:["任职会话","团队任务","成员消息","目标计划"]
                    delegate:Design.DialogAction { required property int index;required property string modelData;text:Design.UiText.get(modelData);primary:panel.section===index;onClicked:panel.section=index }
                }
                Design.DialogAction { text:Design.UiText.get("重新加载");onClicked:if(panel.runtime)panel.runtime.reload() }
            }
            ColumnLayout { visible:panel.section===0;Layout.fillWidth:true;spacing:8
                Label { text:Design.UiText.get("节点任职");color:Design.Theme.secondary }
                Design.DialogSelect { id:assignment;Layout.fillWidth:true;model:panel.configuration.assignments || [];textRole:"name";valueRole:"id" }
                Label { text:Design.UiText.get("职级授权");color:Design.Theme.secondary }
                Design.DialogSelect { id:grant;Layout.fillWidth:true;model:panel.configuration.grants || [];textRole:"name";valueRole:"id" }
                Label { text:Design.UiText.get("允许的工作区");color:Design.Theme.secondary }
                Design.DialogSelect { id:workspace;Layout.fillWidth:true;textRole:"title";valueRole:"workspace"
                    model:{const g=(panel.configuration.grants || []).find(g => g.id===grant.currentValue);return (panel.controller.projects.rows || []).filter(r => r.kind===2 && g && (g.workspaces || []).includes(r.workspace))}
                }
                Label { text:Design.UiText.get("账号（新建 Codex / OpenAI 会话）");color:Design.Theme.secondary }
                Design.DialogSelect { id:profile;Layout.fillWidth:true;model:panel.controller.agent.accounts.rows || [];textRole:"name";valueRole:"id" }
                Label { text:Design.UiText.get("或选择已配置的专属会话（Pi / Claude 等）");color:Design.Theme.secondary }
                Design.DialogSelect { id:existing;Layout.fillWidth:true;textRole:"title";valueRole:"session"
                    model:[{title:Design.UiText.get("新建独立会话"),session:""}].concat((panel.controller.projects.rows || []).filter(r => r.kind===3 && r.workspace===workspace.currentValue))
                }
                Design.DialogAction { text:Design.UiText.get("绑定任职会话");primary:true;enabled:panel.runtime && panel.runtime.writable
                    onClicked:panel.runtime.bind({assignment:assignment.currentValue || "",grant:grant.currentValue || "",workspace:workspace.currentValue || "",profile:profile.currentValue || "",session:existing.currentValue || ""})
                }
                ListView { Layout.fillWidth:true;Layout.preferredHeight:Math.min(contentHeight,180);clip:true;reuseItems:true;model:panel.bindings;spacing:6
                    delegate:ColumnLayout { id:brow;required property var modelData;width:ListView.view.width
                        Label { Layout.fillWidth:true;text:panel.bindingName(brow.modelData);elide:Text.ElideMiddle;color:Design.Theme.secondary }
                        Flow { Layout.fillWidth:true;spacing:6
                            Design.DialogAction { text:Design.UiText.get("打开会话");onClicked:panel.openSession(brow.modelData.id) }
                            Design.DialogAction { text:Design.UiText.get(brow.modelData.state===1?"停用绑定":"恢复绑定");enabled:panel.runtime && panel.runtime.writable;onClicked:panel.runtime.bindingAction(brow.modelData.id,brow.modelData.state===1?0:1) }
                        }
                    }
                }
            }
            ColumnLayout { visible:panel.section===1;Layout.fillWidth:true;spacing:8
                Label { text:Design.UiText.get("执行任职");color:Design.Theme.secondary }
                Design.DialogSelect { id:taskBinding;Layout.fillWidth:true;model:panel.bindingChoices;textRole:"name";valueRole:"id" }
                Design.DialogSelect { id:taskKind;Layout.fillWidth:true;model:[{name:Design.UiText.get("工作任务"),value:1},{name:Design.UiText.get("独立审查"),value:2},{name:Design.UiText.get("集成任务"),value:3}];textRole:"name";valueRole:"value" }
                Design.DialogInput { id:taskTitle;Layout.fillWidth:true;placeholderText:Design.UiText.get("任务标题");maximumLength:120 }
                ScrollView { Layout.fillWidth:true;Layout.preferredHeight:100;clip:true
                    TextArea { id:prompt;wrapMode:TextEdit.Wrap;selectByMouse:true;placeholderText:Design.UiText.get("任务内容");color:Design.Theme.text;background:Rectangle{radius:Design.Theme.controlRadius;color:panel.palette.base;border.color:panel.palette.mid} }
                }
                Label { Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get("前置任务（读取结果需产物读取权限）");color:Design.Theme.secondary }
                ListView { Layout.fillWidth:true;Layout.preferredHeight:Math.min(contentHeight,90);clip:true;reuseItems:true;model:panel.state.tasks || []
                    delegate:Design.DialogCheckBox { required property var modelData;width:ListView.view.width;text:modelData.title;checked:panel.dependencies.includes(modelData.id)
                        onToggled:{const next=panel.dependencies.filter(id => id!==modelData.id);if(checked)next.push(modelData.id);panel.dependencies=next}
                    }
                }
                Design.DialogAction { text:Design.UiText.get("创建待确认任务");primary:true;enabled:panel.runtime && panel.runtime.writable && !!taskTitle.text.trim() && !!prompt.text.trim()
                    onClicked:{const id=panel.runtime.createTask({binding:taskBinding.currentValue || "",title:taskTitle.text,prompt:prompt.text,dependencies:panel.dependencies,kind:taskKind.currentValue || 1});if(id){taskTitle.clear();prompt.clear();panel.dependencies=[];panel.selectedTask=id}}
                }
                ListView { Layout.fillWidth:true;Layout.preferredHeight:260;clip:true;reuseItems:true;cacheBuffer:400;spacing:10;model:(panel.state.tasks || []).slice().reverse()
                    delegate:ColumnLayout { id:trow;required property var modelData;width:ListView.view.width;spacing:6
                        Label { Layout.fillWidth:true;wrapMode:Text.Wrap;text:trow.modelData.title+" · "+panel.stateName(trow.modelData.state);color:Design.Theme.text }
                        Flow { Layout.fillWidth:true;spacing:6
                            Design.DialogAction { visible:trow.modelData.state===0;text:Design.UiText.get("确认执行");primary:true;onClicked:panel.act(trow.modelData.id,1) }
                            Design.DialogAction { visible:[0,1,2,3,8].includes(trow.modelData.state);text:Design.UiText.get("停止或取消");onClicked:panel.act(trow.modelData.id,2) }
                            Design.DialogAction { visible:trow.modelData.state===3;text:Design.UiText.get("允许当前审批");onClicked:panel.act(trow.modelData.id,4) }
                            Design.DialogAction { visible:trow.modelData.state===3;text:Design.UiText.get("拒绝当前审批");onClicked:panel.act(trow.modelData.id,5) }
                            Design.DialogAction {
                                visible: trow.modelData.state === 7
                                readonly property bool graphPending: visible && (panel.state.graphRuns || []).some(
                                    r => r.id === trow.modelData.workflow && r.state === 7)
                                text: Design.UiText.get(graphPending ? "核对执行" : "核对后关闭")
                                onClicked: {
                                    if (graphPending) recovery.begin(trow.modelData.workflow, trow.modelData.id, trow.modelData.dispatch)
                                    else { panel.closingTask = trow.modelData.id; uncertain.open() }
                                }
                            }
                            Design.DialogAction { visible:trow.modelData.kind===2 && trow.modelData.state===4 && trow.modelData.reviewDecision===0;text:Design.UiText.get("审查通过");onClicked:panel.act(trow.modelData.id,6) }
                            Design.DialogAction { visible:trow.modelData.kind===2 && trow.modelData.state===4 && trow.modelData.reviewDecision===0;text:Design.UiText.get("要求返工");onClicked:reviewFeedback.review(trow.modelData.id) }
                            Design.DialogAction { text:Design.UiText.get("查看执行会话");onClicked:panel.openSession(trow.modelData.binding) }
                            Design.DialogAction { visible:!!trow.modelData.result;text:Design.UiText.get("结果");onClicked:panel.selectedTask=panel.selectedTask===trow.modelData.id?"":trow.modelData.id }
                            Design.DialogAction { visible:[5,6,7,8].includes(trow.modelData.state);text:Design.UiText.get("准备新任务");onClicked:{taskTitle.text=trow.modelData.title.slice(0,120);prompt.text=trow.modelData.prompt;panel.dependencies=trow.modelData.dependencies || [];taskKind.currentIndex=taskKind.model.findIndex(k => k.value===trow.modelData.kind);taskBinding.currentIndex=taskBinding.model.findIndex(b => b.id===trow.modelData.binding)} }
                        }
                        TextArea { visible:panel.selectedTask===trow.modelData.id && !!trow.modelData.result;Layout.fillWidth:true;Layout.preferredHeight:visible?140:0;readOnly:true;selectByMouse:true;wrapMode:TextEdit.Wrap;text:visible?trow.modelData.result:"";color:Design.Theme.text;background:Rectangle{radius:Design.Theme.controlRadius;color:panel.palette.base} }
                    }
                }
            }
            ColumnLayout { visible:panel.section===2;Layout.fillWidth:true;spacing:8
                Label { text:Design.UiText.get("发送任职");color:Design.Theme.secondary }
                Design.DialogSelect { id:sender;Layout.fillWidth:true;model:panel.bindingChoices;textRole:"name";valueRole:"id" }
                Label { text:Design.UiText.get("接收任职");color:Design.Theme.secondary }
                Design.DialogSelect { id:recipient;Layout.fillWidth:true;model:panel.bindingChoices;textRole:"name";valueRole:"id" }
                Design.DialogInput { id:message;Layout.fillWidth:true;placeholderText:Design.UiText.get("成员消息");maximumLength:8192 }
                Design.DialogAction { text:Design.UiText.get("发送成员消息");primary:true;enabled:panel.runtime && panel.runtime.writable
                    onClicked:if(panel.runtime.sendMessage({sender:sender.currentValue || "",recipient:recipient.currentValue || "",text:message.text}))message.clear()
                }
                Label { Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get("未读消息在接收任职的下一任务取用，投递前重验双方权限；确认已读后不再附带。");color:Design.Theme.secondary }
                ListView { Layout.fillWidth:true;Layout.preferredHeight:220;clip:true;reuseItems:true;spacing:8;model:(panel.state.messages || []).slice().reverse()
                    delegate:ColumnLayout { id:mrow;required property var modelData;width:ListView.view.width
                        Label { Layout.fillWidth:true;wrapMode:Text.Wrap;text:mrow.modelData.text;color:Design.Theme.text }
                        Design.DialogAction { visible:mrow.modelData.state===0;text:Design.UiText.get("确认已读");onClicked:panel.runtime.acknowledge(mrow.modelData.id,mrow.modelData.recipient) }
                    }
                }
            }
            Design.TeamPlanPane { onRecoveryRequested: workflow => recovery.begin(workflow); visible:panel.section===3;Layout.fillWidth:true;runtime:panel.runtime;bindings:panel.bindings;choices:panel.bindingChoices }
            Label { visible:panel.section!==3 && !!panel.runtime && !!panel.runtime.error;Layout.fillWidth:true;wrapMode:Text.Wrap;text:panel.runtime?Design.UiText.get(panel.runtime.error):"";color:panel.warningBorder }
        }
    }
    footer:Design.WorkbenchDialogActions { primaryText:Design.UiText.get("完成");onPrimaryRequested:panel.close();onCancelled:panel.close() }
}
