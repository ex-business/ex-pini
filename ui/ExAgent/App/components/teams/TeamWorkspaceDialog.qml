pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

Design.WorkbenchDialog {
    id: panel
    title: Design.UiText.get("微型团队")
    sizeClass: WorkbenchDialog.Wide
    modal: true
    focus: true
    anchors.centerIn: Overlay.overlay
    required property var controller
    signal runtimeRequested()
    readonly property var configuration: directory.data
    closePolicy: dirty ? Popup.NoAutoClose : Popup.CloseOnEscape
    property string initialRecord: ""
    property int initialSection: 0
    function refresh() { directory.reload() }
    function begin(team) { beginRecord(0,team) }
    function beginRecord(section, record) { initialSection=section; initialRecord=record || ""; open() }
    property bool dirty: false
    property var pendingAction: null
    property var draft: ({})
    property var executionPreview: ({})
    property int section: 0
    property string selectedId: ""
    readonly property var keys: ["teams", "positions", "grades", "members", "bindings", "grants", "endpoints", "assignments"]
    readonly property var rows: directory.data[keys[section]] || []
    readonly property var positions: directory.data.positions || []
    readonly property var grades: directory.data.grades || []
    readonly property var teams: directory.data.teams || []
    readonly property var directory: panel.controller.directory
    readonly property var fieldDefinitions: [
        [],
        [{key:"teamId",label:"所属团队",collection:"teams"},{key:"responsibility",label:"职责"}],
        [{key:"positionId",label:"所属职位",collection:"positions"},{key:"adapter",label:"Agent 适配器"},{key:"model",label:"模型 ID"}],
        [{key:"teamId",label:"所属团队",collection:"teams"},{key:"positionId",label:"职位",collection:"positions"},{key:"gradeId",label:"职级",collection:"grades"}],
        [{key:"teamId",label:"所属团队",collection:"teams"},{key:"projectId",label:"项目",collection:"projects"}],
        [{key:"bindingId",label:"团队项目绑定",collection:"bindings"},{key:"gradeId",label:"职级",collection:"grades"}],
        [{key:"instanceId",label:"Pini 执行实例",collection:"instances"},{key:"capacity",label:"并发额度（1—16）",numeric:true}],
        [{key:"endpointId",label:"执行节点",collection:"endpoints"},{key:"memberId",label:"任职成员",collection:"members"}]
    ]
    function choices(collection) {
        if (collection === "instances") return [{id:"local",name:Design.UiText.get("当前本地 Pini 实例")}]
        if (collection === "projects") return (controller.projects.rows || []).filter(r => r.kind === 1).map(r => ({id:r.project,name:r.title || r.project}))
        return directory.data[collection] || []
    }
    function setField(key,value) { const next=Object.assign({},draft);next[key]=value;draft=next;executionPreview={};dirty=true }
    readonly property var capabilities: [
        {id:"project.discover",name:"显示项目"},{id:"repository.read",name:"读取代码"},
        {id:"repository.write",name:"修改代码"},{id:"execution.run",name:"运行工具"},
        {id:"conversation.read",name:"读取会话"},{id:"conversation.send",name:"发送消息"},
        {id:"artifact.read",name:"读取产物"},{id:"artifact.write",name:"提交产物"},
        {id:"review.create",name:"创建审查"},{id:"git.stage",name:"暂存"},
        {id:"git.commit",name:"提交"},{id:"git.push",name:"推送"},{id:"git.merge",name:"合并"},
        {id:"knowledge.read",name:"读取知识"},{id:"knowledge.propose",name:"提议知识更新"}
    ]
    function scopeProject() {
        if (section === 4) return draft.projectId || ""
        const binding=(directory.data.bindings || []).find(r => r.id === draft.bindingId)
        return binding ? binding.projectId : ""
    }
    function toggleValue(key,value,checked) {
        const values=(draft[key] || []).filter(v => v !== value)
        if (checked) values.push(value)
        setField(key,values)
    }
    function clearForm() { selectedId = ""; name.text = ""; draft = section === 6 ? {instanceId:"local",capacity:2,state:0} : {}; executionPreview = {}; localError.text = ""; dirty=false }
    function requestChange(action) {
        if (dirty) { pendingAction=action; discard.open() }
        else action()
    }
    Design.WorkbenchConfirmDialog {
        id: discard
        title: Design.UiText.get("未保存的团队配置")
        message: Design.UiText.get("放弃当前修改并继续？")
        primaryText: Design.UiText.get("放弃修改")
        destructive: true
        onPrimaryRequested: {
            panel.dirty=false
            const action=panel.pendingAction;panel.pendingAction=null
            close();if (action) action()
        }
        onRejected: panel.pendingAction=null
    }
    onOpened: {
        directory.reload(); section=initialSection; clearForm()
        const row=rows.find(t => t.id===initialRecord)
        if (row) { selectedId=row.id; name.text=row.name; draft=Object.assign({},row); dirty=false }
        initialRecord=""; initialSection=0
        name.forceActiveFocus(Qt.PopupFocusReason)
    }
    contentItem: ScrollView {
        Keys.onEscapePressed: panel.requestChange(() => panel.close())
        id: body
        clip: true
        contentWidth: availableWidth
        implicitHeight: Math.min(form.implicitHeight,panel.maximumBodyHeight)
        ColumnLayout {
        id: form
        width: body.availableWidth
        spacing: 12
        Flow {
            Layout.fillWidth: true
            spacing: 6
            Repeater {
                model: ["团队", "职位", "职级", "成员", "项目绑定", "职级授权", "执行节点", "节点任职"]
                delegate: Design.WorkbenchTab {
                    required property int index
                    required property string modelData
                    text: Design.UiText.get(modelData)
                    checked: panel.section === index
                    onClicked: {
                        if (!checked) panel.requestChange(() => { panel.section = index; panel.clearForm() })
                    }
                }
            }
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
        Label {
            Layout.fillWidth: true
            text: Design.UiText.get(panel.section === 0 ? "先为团队命名，再添加职位、职级和成员。" : "本地团队配置 · 职位共享技能，职级绑定模型与项目授权。配置完成后，在执行工作台绑定任职并派发任务。")
            wrapMode: Text.Wrap
            color: Design.Theme.secondary
            font.pixelSize: Design.Theme.bodySize
        }
        GridLayout {
            columns: panel.width < 650 ? 1 : 2
            Layout.fillWidth: true
            ListView {
                visible: panel.rows.length > 0
                Layout.alignment: Qt.AlignTop
                Layout.fillWidth: panel.width < 650
                Layout.preferredWidth: 200; Layout.preferredHeight: panel.width < 650 ? 100 : 280
                clip: true; model: panel.rows
                ScrollBar.vertical: ScrollBar {}
                delegate: AbstractButton {
                    id: entry
                    required property var modelData
                    width: ListView.view.width
                    height: Design.Theme.controlHeight
                    text: modelData.name
                    hoverEnabled: true
                    Accessible.name: text
                    contentItem: Text { text: entry.text; textFormat: Text.PlainText; elide: Text.ElideRight; verticalAlignment: Text.AlignVCenter; color: Design.Theme.text; leftPadding: 10 }
                    background: Rectangle { radius: Design.Theme.controlRadius; color: panel.selectedId === entry.modelData.id ? Design.Theme.selected : entry.hovered ? Design.Theme.hover : "transparent" }
                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                    onClicked: panel.requestChange(() => {
                        panel.selectedId = entry.modelData.id; name.text = entry.modelData.name
                        panel.draft = Object.assign({}, entry.modelData)
                        panel.executionPreview = {}; panel.dirty=false
                    })
                }

            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignTop
                Layout.columnSpan: panel.width >= 650 && !panel.rows.length ? 2 : 1
                Label { text: Design.UiText.get(panel.section === 0 ? "团队名称" : "名称"); color: Design.Theme.text; font.pixelSize: Design.Theme.bodySize }
                Design.DialogInput { id: name; Accessible.name: Design.UiText.get(panel.section === 0 ? "团队名称" : "名称"); Layout.fillWidth: true; placeholderText: Design.UiText.get("名称"); onTextEdited: { panel.dirty=true; panel.executionPreview={} } }
                Repeater {
                    model: panel.fieldDefinitions[panel.section]
                    delegate: ColumnLayout {
                        id: field
                        required property var modelData
                        Layout.fillWidth: true
                        Label { text: Design.UiText.get(field.modelData.label); color: Design.Theme.secondary }
                        Design.DialogInput {
                            visible: !field.modelData.collection
                            Layout.fillWidth: true
                            text: panel.draft[field.modelData.key] || ""
                            onTextEdited: panel.setField(field.modelData.key,field.modelData.numeric ? Number(text) : text)
                        }
                        Design.DialogSelect {
                            visible: !!field.modelData.collection
                            Layout.fillWidth: true
                            model: field.modelData.collection ? panel.choices(field.modelData.collection) : []
                            textRole: "name"; valueRole: "id"
                            currentIndex: model.findIndex(r => r.id === panel.draft[field.modelData.key])
                            onActivated: panel.setField(field.modelData.key,currentValue)
                        }
                    }
                }
                Design.TeamSkillEditor {
                    visible: panel.section === 1 || panel.section === 2
                    Layout.fillWidth: true
                    skills: panel.draft.skills || []
                    onEdited: value => panel.setField("skills",value)
                }
                ScrollView {
                    visible: panel.section === 4 || panel.section === 5
                    Layout.fillWidth: true; Layout.preferredHeight: 200
                    clip: true; contentWidth: availableWidth
                    ColumnLayout {
                        width: parent.width
                        Label { text: Design.UiText.get("允许的操作"); color: Design.Theme.secondary }
                        Repeater {
                            model: panel.capabilities
                            delegate: Design.DialogCheckBox {
                                required property var modelData
                                text: Design.UiText.get(modelData.name)
                                checked: (panel.draft.capabilities || []).includes(modelData.id)
                                onToggled: panel.toggleValue("capabilities",modelData.id,checked)
                            }
                        }
                        Label { text: Design.UiText.get("允许的工作区"); color: Design.Theme.secondary }
                        Repeater {
                            model: (panel.controller.projects.rows || []).filter(r => r.kind === 2 && r.project === panel.scopeProject())
                            delegate: Design.DialogCheckBox {
                                required property var modelData
                                text: modelData.title || modelData.workspace
                                checked: (panel.draft.workspaces || []).includes(modelData.workspace)
                                onToggled: panel.toggleValue("workspaces",modelData.workspace,checked)
                            }
                        }
                    }
                }
                Design.DialogCheckBox {
                    visible: panel.section === 2 || panel.section >= 4
                    text: Design.UiText.get(panel.section === 2 ? "发布职级配置" : panel.section === 6 ? "启用执行节点" : panel.section === 7 ? "启用节点任职" : "启用授权配置")
                    checked: panel.draft.state === 1
                    onToggled: panel.setField("state",checked ? 1 : 0)
                }
                Label { visible: panel.section === 4 || panel.section === 5; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("没有勾选即不授权。此处保存配置，尚不启动成员执行。"); color: Design.Theme.secondary }
                Design.DialogAction {
                    visible: panel.section === 3 && !!panel.selectedId
                    text: Design.UiText.get("预览成员有效配置")
                    onClicked: panel.executionPreview = directory.previewExecution(panel.selectedId)
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                    visible: panel.section === 3 && Object.keys(panel.executionPreview).length > 0
                    text: panel.executionPreview.ok
                        ? panel.executionPreview.position + " / " + panel.executionPreview.grade + "\n"
                          + panel.executionPreview.adapter + " · " + panel.executionPreview.model + "\n"
                          + Design.UiText.get("合并后的技能引用") + ": " + (panel.executionPreview.skills || []).map(s => s.id + "@" + s.version).join(", ")
                          + "\n" + Design.UiText.get("配置预览尚未验证模型与技能内容可用性，不会启动执行。")
                        : panel.executionPreview.error || ""
                    color: panel.executionPreview.ok ? Design.Theme.secondary : Design.Theme.danger
                }
                RowLayout {
                    Design.DialogAction {
                        text: Design.UiText.get("保存"); primary: true; enabled: !!name.text.trim()
                        onClicked: {
                            const row = Object.assign({},panel.draft)
                            row.name = name.text.trim(); row.id = panel.selectedId
                            if (panel.section === 0) row.organizationId = "local"
                            if (panel.section === 1 || panel.section === 2) row.skills = row.skills || []
                            if (panel.section === 2) row.state = row.state === undefined ? 0 : row.state
                            if (panel.section === 4 || panel.section === 5) { row.state=row.state === undefined ? 0 : row.state;row.workspaces=row.workspaces || [];row.capabilities=row.capabilities || [] }
                            if (panel.section >= 6) row.state=row.state === undefined ? 0 : row.state
                            if (panel.section === 6) { row.instanceId=row.instanceId || "local";row.capacity=row.capacity === undefined ? 2 : row.capacity }
                            if (directory.put(panel.keys[panel.section], row, directory.data.revision)) panel.clearForm()
                        }
                    }
                    Design.DialogAction { visible: !!panel.selectedId || panel.dirty; quiet: true; text: Design.UiText.get("新增"); onClicked: panel.requestChange(() => panel.clearForm()) }
                    Design.DialogAction { quiet: true; text: Design.UiText.get("重新加载"); onClicked: panel.requestChange(() => { directory.reload(); panel.clearForm() }) }
                }
            }
        }
        Label { id: localError; Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.danger }
        Label { Layout.fillWidth: true; visible: !!directory.error; text: directory.error; wrapMode: Text.Wrap; color: Design.Theme.danger }
    }
    }
    footer: Design.WorkbenchDialogActions {
        Keys.onEscapePressed: panel.requestChange(() => panel.close())
        primaryText: Design.UiText.get("完成")
        secondaryText: Design.UiText.get("执行工作台")
        onSecondaryRequested: panel.requestChange(() => {panel.close();panel.runtimeRequested()})
        onPrimaryRequested: panel.requestChange(() => panel.close())
        onCancelled: panel.requestChange(() => panel.close())
    }
}
