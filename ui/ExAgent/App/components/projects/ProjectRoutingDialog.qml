pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Design.WorkbenchDialog {
    id: root
    required property var runtime
    required property string projectId
    property var appendSuggestion: null
    property string requirementId: ""
    property string target: ""
    signal executionStarted()
    property string demand: ""
    property var dataView: ({})
    property var selected: []
    property string team: ""
    property string feedback: ""
    property bool failed: false
    property int mode: 0
    property var plan: ({})
    property var source: ({})
    property var roles: ({})
    readonly property var graph: sourceIndex.currentIndex > 0 ? source.versions?.[sourceIndex.currentIndex-1]?.graph || ({}) : source.graph || ({})
    readonly property var people: (dataView.employees || []).filter(p=>p.team===team)
    readonly property var choices: [{id:"",name:Design.UiText.get("选择团队")}].concat(dataView.choices||[])
    readonly property var templates: [{id:"",name:Design.UiText.get("未绑定")}].concat(dataView.templates||[])
    readonly property var labels: ["默认流程","缺陷修复","代码审查","新功能"]
    parent: Overlay.overlay
    title: Design.UiText.get("项目团队与流程")
    centered: true
    modal: true
    sizeClass: Design.WorkbenchDialog.Wide
    onProjectIdChanged: if (visible) close()
    onRequirementIdChanged: if (visible) close()
    function refresh() {
        dataView=runtime.projectRouting(target)
        team=dataView.binding?.team||""
        selected=dataView.binding?.routes||[]
        source=runtime.workflowGraph(target)
        feedback=dataView.error||source.error||""
        failed=!!feedback
    }
    function begin(page) {
        target=projectId
        demand=requirementId
        refresh()
        sourceIndex.currentIndex=0
        intent.currentIndex=0
        changePage(page)
        open()
    }
    function prepare() {
        const next={}
        for (const n of graph.nodes||[]) if(n.kind===1) next[n.id]=dataView.roles?.[n.employee]||""
        roles=next
        templateName.text=graph.name||""
    }
    function changePage(page) {
        mode=page
        feedback=dataView.error||""
        failed=!!feedback
        if(page===1)prepare()
        if(page===2)preview()
        const viewport=scroll.contentItem as Flickable
        if(viewport)viewport.contentY=viewport.originY
    }
    function preview(){
        batchAuthorization.checked=false
        plan=runtime.requirementRoute(target,demand,intent.currentIndex-1)
        feedback=plan.error||""
        failed=!!feedback
    }
    function choose(i,t,v) {
        const next=selected.filter(r=>r.intent!==i)
        if(t?.id)next.push({intent:i,id:t.id,version:v})
        selected=next
    }
    function apply(){
        if(target!==projectId || demand!==requirementId)return
        if (mode===2 && plan.localWeb && !batchAuthorization.checked) return
        const error=mode===0?runtime.bindProjectRoutes(target,dataView.binding.revision,{team:team,routes:selected})
            :mode===1?runtime.shareWorkflow(target,sourceIndex.currentIndex,templateName.text,dataView.revision,roles)
            :plan.localWeb?runtime.runLocalWebRoute(target,demand,intent.currentIndex-1,plan.stamp)
            :runtime.runRequirementRoute(target,demand,intent.currentIndex-1,plan.stamp)
        if(error){
            if (mode===2 && plan.localWeb) preview()
            feedback=error
            failed=true
            return
        }
        // 启动接口的空字符串也可能来自断连。按本次确认版核实回执，不跳转到其他批次。
        if (mode === 2 && plan.localWeb) {
            const delivered = runtime.conversationDelivery(target, demand, plan.graph.requirementVersion)
            if (!delivered?.id || "delivery-" + delivered.id !== plan.localWeb.directory) {
                feedback = Design.UiText.get("未收到本批启动回执，请核对运行历史，勿重复启动。")
                failed = true
                plan = ({})
                batchAuthorization.checked = false
                return
            }
        }
        // 执行已落盘，立即返回原会话，不要求再查找运行历史。
        if (mode === 2) { close(); executionStarted(); return }
        const message=["绑定已保存，已有执行批次保持原版本。","已发布到本机流程库。请在项目绑定中选择版本。"][mode]
        refresh()
        changePage(0)
        feedback=message
    }
    component Note: Design.InterfaceLabel {
        Layout.fillWidth: true
        font.pixelSize: Design.Theme.bodySize
        color: Design.Theme.secondary
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
    }
    contentItem: ColumnLayout {
        spacing: 12
        Flow {
            Layout.fillWidth: true
            Layout.preferredHeight: childrenRect.height
            spacing: 4
            Repeater {
                model: root.demand ? ["项目绑定","发布模板","执行需求"] : ["项目绑定","发布模板"]
                delegate: Design.DialogAction {
                    required property int index
                    required property string modelData
                    text: Design.UiText.get(modelData)
                    primary: root.mode===index
                    onClicked: root.changePage(index)
                }
            }
        }
        ScrollView {
            id: scroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: availableWidth
            clip: true
            ColumnLayout {
                width: scroll.availableWidth
                spacing: 14
                ColumnLayout {
                    visible: root.mode===0
                    Layout.fillWidth: true
                    spacing: 10
                    Note {text:Design.UiText.get("执行团队")}
                    Design.DialogSelect {
                        Layout.fillWidth: true
                        model:root.choices; textRole:"name"
                        currentIndex:root.choices.findIndex(t=>t.id===root.team)
                        onActivated:i=>root.team=root.choices[i].id
                    }
                    Note {
                        text:root.people.map(p=>p.role===p.name?p.name:p.role+" · "+p.name).join("    ") || Design.UiText.get("绑定只共享配置目录，员工执行仍需单独授权。")
                    }
                    Repeater {
                        model: root.labels
                        delegate: RowLayout {
                            id: row
                            required property int index
                            required property string modelData
                            readonly property var binding:root.selected.find(r=>r.intent===index)
                            readonly property var entry:root.templates.find(t=>t.id===binding?.id)
                            Layout.fillWidth:true
                            Note {Layout.fillWidth:false; Layout.preferredWidth:70;text:Design.UiText.get(row.modelData)}
                            Design.DialogSelect {
                                Layout.fillWidth:true; Layout.minimumWidth:60
                                model:root.templates; textRole:"name"
                                currentIndex:row.binding?root.templates.findIndex(t=>t.id===row.binding?.id):0
                                onActivated:i=>root.choose(row.index,root.templates[i],root.templates[i].latest)
                            }
                            Design.DialogSelect {
                                Layout.preferredWidth:100
                                enabled:!!row.entry
                                model: Array.from({length:row.entry?.latest||0},(_,i)=>"v"+(i+1)+(i+1===row.entry.latest && row.binding?.version<i+1?" ↑":""))
                                currentIndex:(row.binding?.version||0)-1
                                onActivated:i=>root.choose(row.index,row.entry,i+1)
                            }
                        }
                    }
                    Note {text:Design.UiText.get(root.templates.length===1?"流程库为空。可将当前项目流程发布为可复用模板。":"未匹配的需求使用默认流程。选择新版本并确认后，仅对新批次生效。")}
                    Repeater {
                        model:root.selected
                        delegate:Note {
                            required property var modelData
                            readonly property var info:root.templates.find(t=>t.id===modelData.id)
                            text:(info?.name||"")+" · v"+modelData.version+(info?.latest>modelData.version?"   ↑ v"+info.latest:"")+"    "+(info?.versions?.[modelData.version-1]||[]).join(" / ")
                        }
                    }
                }
                ColumnLayout {
                    visible: root.mode===1
                    Layout.fillWidth:true
                    Note {text:Design.UiText.get("模板复制节点、指令和连线。请移除私密信息，员工按目标项目的职位重新匹配。同名模板追加版本。")}
                    Design.DialogSelect {
                        id:sourceIndex
                        Layout.fillWidth:true
                        model:[Design.UiText.get("已保存草稿")].concat((root.source.versions||[]).map(v=>"v"+v.revision+" · "+v.graph.name))
                        onActivated:root.prepare()
                    }
                    Design.DialogInput {id:templateName;Layout.fillWidth:true;maximumLength:80;placeholderText:Design.UiText.get("模板名称")}
                    Repeater {
                        model:(root.graph.nodes||[]).filter(n=>n.kind===1)
                        delegate: ColumnLayout {
                            required property var modelData
                            Layout.fillWidth:true
                            Note {text:parent.modelData.name+"   "+(parent.modelData.prompt||"")}
                            Design.DialogInput {
                                Layout.fillWidth:true
                                placeholderText:Design.UiText.get("此节点需要的职位")
                                maximumLength:120
                                text:root.roles[parent.modelData.id]||""
                                onTextEdited:root.roles[parent.modelData.id]=text
                            }
                        }
                    }
                }
                ColumnLayout {
                    visible:root.mode===2
                    Layout.fillWidth:true
                    Design.DialogSelect {
                        id:intent
                        Layout.fillWidth:true
                        model:[Design.UiText.get("自动匹配")].concat(root.labels.map(l=>Design.UiText.get(l)))
                        onActivated:root.preview()
                    }
                    Note {visible:!!root.plan.name;text:(root.plan.name||"")+" · v"+(root.plan.version||"")}
                    Note {text:root.plan.assignments||""}
                    Note {visible:!!root.plan.issues;text:root.plan.issues||"";color:Design.Theme.text}
                    Design.DialogAction {
                        visible:!!root.plan.issues && !!root.appendSuggestion
                        text:Design.UiText.get("在会话中讨论人员配置")
                        onClicked:{
                            const advice=Design.UiText.get("请根据以下流程岗位检查给出人员配置建议。已有员工只核对任职和授权，缺少员工再提出补员方案，不要直接执行。")
                            if(root.appendSuggestion(advice+"\n"+root.plan.issues))root.close()
                        }
                    }
                    Note {
                        visible: !!root.plan.localWeb
                        text: root.plan.localWeb ? Design.UiText.get("本批工作区") + "  " + root.plan.localWeb.workspace
                              + "\n" + root.plan.localWeb.capabilities : ""
                    }
                    Note {text:root.plan.goal||""}
                    Note {text:root.plan.steps||""}
                    Note {visible:!!root.plan.stamp;text:Design.UiText.get("确认后将派发任务并使用模型额度。人工审批仅等待对应分支。")}
                }
            }
        }
        Note {
            visible: root.mode===2 && !!root.plan.localWeb
            text: root.plan.localWeb?.scope || ""
            color: Design.Theme.text
        }
        CheckBox {
            id: batchAuthorization
            visible: root.mode===2 && !!root.plan.localWeb
            text: Design.UiText.get("仅授权本批交接与离线取证")
            font.pixelSize: Design.Theme.bodySize
        }
        Note {visible:!!root.feedback;text:Design.UiText.get(root.feedback);color:root.failed?Design.Theme.text:Design.Theme.accent}
        RowLayout {
            Layout.fillWidth:true
            Item {Layout.fillWidth:true}
            Design.DialogAction {text:Design.UiText.get("关闭");onClicked:root.close()}
            Design.DialogAction {
                primary:true
                enabled:root.runtime.writable && !root.dataView.error && (root.mode===0|| (root.mode===1?!!root.graph.nodes:!!root.plan.stamp && (!root.plan.localWeb || batchAuthorization.checked)))
                text:Design.UiText.get(root.mode===2 && root.plan.localWeb ? "确认本批本地交付" : ["确认绑定","确认发布","确认并启动"][root.mode])
                onClicked:root.apply()
            }
        }
    }
}
