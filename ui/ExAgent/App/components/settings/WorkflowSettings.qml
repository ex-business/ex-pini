pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ScrollView {
    id: root
    required property var controller
    required property string project
    required property string session
    required property int page
    signal pageRequested(int nextPage)
    signal saved()
    readonly property var runtime: controller.teamRuntime
    readonly property var router: runtime.triggers
    readonly property bool policy: page === 1
    // 默认先看本次流程快照，展开编辑后才允许预览时限；切换流程清除编辑态。
    property bool editingTiming: false
    property var graph: ({})
    property var sources: []
    property int outlet: 0
    property bool documentEnabled: false
    property string destination: ""
    property var history: []
    readonly property var targets: trigger?.deliveryTargets || []
    readonly property var chosen: targets.find(t => t.key === destination)
    readonly property var latest: history.find(e => e.trigger === trigger?.id && e.delivery)

    function targetTitle(t) {
        if (!t) return Design.UiText.get(destination ? "目标已失效" : "不额外投递")
        const kind = t.channel ? (t.channel === 1 ? "回复来源" : "外部动作")
                               : (t.version ? "下游流程" : "内部任务")
        return Design.UiText.get(kind) + " · " + t.name + (t.version ? " · v" + t.version : "")
    }
    property string feedback: ""
    property string preview: ""
    readonly property var trigger: sources[source.currentIndex]
    contentWidth: availableWidth
    clip: true

    function resetPreview() { preview = ""; feedback = "" }
    function selectSource() {
        resetPreview()
        destination = trigger?.deliveryTarget || ""
        documentEnabled = trigger?.document === 1
        outlet = trigger?.resultOutlet || 2
    }
    function load() {
        editingTiming = false
        resetPreview()
        graph = runtime.workflowGraph(project)
        const timing = graph.graph?.approvalTiming
        remind.text = String(timing?.remindSeconds ?? 900)
        escalate.text = String(timing?.escalateSeconds ?? 3600)
        // 重新读取或保存后按 ID 保持来源，不能将回执挂到第一个触发器上。
        const previous = trigger?.id
        const current = router.overview(session)
        history = current.events || []
        sources = (current.triggers || []).filter(t => t.kind === 2 && t.project === project)
        source.currentIndex = sources.length ? Math.max(0,sources.findIndex(t => t.id === previous)) : -1
        selectSource()
        feedback = current.error || (policy ? graph.error : "") || ""
    }
    Component.onCompleted: load()
    onPageChanged: if (column && page > 0 && page < 3) load()

    function outletLabel(value) {
        return Design.UiText.get(["","仅本地保留","来源查询全文","来源查询前 280 字符"][value])
    }
    function check(apply) {
        feedback = ""
        if (session !== controller.currentSessionId || !runtime.writable || (apply && !preview)) return
        if (policy) {
            // 预览与确认都重读任职和修订；草稿永远不能覆盖已发布版本。
            const scope = router.overview(session)
            const latest = runtime.workflowGraph(project)
            if (scope.error || scope.project !== project || latest.error || latest.revision !== graph.revision || !graph.graph) {
                feedback = scope.error || latest.error || "流程已更新，请重新打开后编辑。"
                preview = ""
                return
            }
            const r = Number(remind.text), e = Number(escalate.text)
            if (!remind.acceptableInput || !escalate.acceptableInput || r < 60 || r > 604800 || e < 120 || e > 1209600 || e <= r) {
                feedback = "提醒须为 60–604800 秒，升级须为 120–1209600 秒且晚于提醒。"
                preview = ""
                return
            }
            if (!apply) {
                preview = Design.UiText.format("提醒 %1 秒 · 升级 %2 秒",[r,e]) + "\n"
                        + Design.UiText.get("仅保存流程草稿。发布后用于新批次，旧审批保持原时限。")
                return
            }
            const next = JSON.parse(JSON.stringify(graph.graph))
            next.approvalTiming = {remindSeconds:r, escalateSeconds:e}
            if (!runtime.saveWorkflowGraph(project,{graph:next,versions:graph.versions},graph.revision)) {
                feedback = runtime.error; preview = ""; return
            }
        } else {
            if (!trigger) return
            const result = router.configureOutlet(session,trigger.id,trigger.revision,outlet,documentEnabled ? 1 : 0,destination,apply)
            if (!result.ok) {feedback = result.error; preview = ""; return}
            if (!apply) {
                preview = trigger.name + " · v" + trigger.revision + "\n"
                        + outletLabel(trigger.resultOutlet || 2) + " → " + outletLabel(outlet)
                        + "\n" + (documentEnabled ? Design.UiText.get("生成文档") + " · " : "") + targetTitle(chosen)
                        + "\n" + Design.UiText.get("只影响新事件，不启动监听，不重发历史结果。")
                return
            }
        }
        load()
        if (!feedback) feedback = policy ? "已保存草稿" : "已保存结果出口"
        saved()
    }
    component Copy: Label {
        Layout.fillWidth: true
        textFormat: Text.PlainText; wrapMode: Text.Wrap
        color: Design.Theme.secondary; font.pixelSize: Design.Theme.bodySize
    }
    ColumnLayout {
        id: column
        width: root.availableWidth - 8
        spacing: 16
        // 其他设置统一从流程操作菜单进入，避免正文重复一排导航按钮。
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Copy {
                text: Design.UiText.get("流程助手") + " · " + Design.UiText.get(root.policy ? "交互策略" : "输出与回复")
                color: Design.Theme.text
                font.weight: Font.Medium
            }
            Design.DialogAction { text: Design.UiText.get("返回会话"); quiet: true; onClicked: root.pageRequested(0) }
        }
        ColumnLayout {
            Layout.fillWidth: true; visible: root.policy; spacing: 12
            Copy { text: Design.UiText.get("按已发布的连线自动继续。普通询问不阻断执行，必要审批只等待依赖分支。") }
            Copy { text: Design.UiText.get("超时与升级"); color:Design.Theme.text; font.weight:Font.Medium }
            Copy { text: Design.UiText.get("从审批请求创建时计时。提醒后升级通知，未回复不代表批准。") }
            Copy {
                visible: !!root.graph.graph && !root.editingTiming
                color: Design.Theme.text
                text: Design.UiText.format("提醒 %1 秒 · 升级 %2 秒", [remind.text, escalate.text])
            }
            Design.DialogAction {
                visible: !!root.graph.graph && !root.editingTiming && root.runtime.writable
                text: Design.UiText.get("调整提醒与升级时间")
                onClicked: {
                    root.editingTiming = true
                    remind.forceActiveFocus()
                }
            }
            GridLayout {
                visible: root.editingTiming
                Layout.fillWidth: true; columns: width < 380 ? 1 : 2; columnSpacing:12;rowSpacing:8
                Label {text:Design.UiText.get("提醒时间（秒）");color:Design.Theme.text;font.pixelSize:Design.Theme.bodySize}
                Design.DialogInput {
                    id: remind; Layout.fillWidth:true; Layout.maximumWidth:180
                    Accessible.name: Design.UiText.get("提醒时间（秒）")
                    validator:RegularExpressionValidator {regularExpression:/[1-9][0-9]{1,5}/}
                    onTextChanged:root.resetPreview()
                }
                Label {text:Design.UiText.get("升级时间（秒）");color:Design.Theme.text;font.pixelSize:Design.Theme.bodySize}
                Design.DialogInput {
                    id: escalate; Layout.fillWidth:true; Layout.maximumWidth:180
                    Accessible.name: Design.UiText.get("升级时间（秒）")
                    validator:RegularExpressionValidator {regularExpression:/[1-9][0-9]{2,6}/}
                    onTextChanged:root.resetPreview()
                }
            }
            Copy {visible:!root.graph.graph;text:Design.UiText.get("先在流程会话中创建流程草稿。")}
        }
        ColumnLayout {
            Layout.fillWidth: true; visible: !root.policy; spacing:12
            Copy { text: Design.UiText.get("来源只能凭已授权签名查询本次事件。允许查询不代表已送达。") }
            Copy { visible:!root.trigger; text:Design.UiText.get("尚无消息触发器。请先在会话中配置消息来源。") }
            Design.DialogSelect {
                id:source; visible:!!root.trigger; Layout.fillWidth:true; Layout.maximumWidth:520
                Accessible.name:Design.UiText.get("消息触发器");model:root.sources;textRole:"name"
                onActivated: root.selectSource()
            }
            Flow {
                visible:!!root.trigger; Layout.fillWidth:true; Layout.preferredHeight:implicitHeight;spacing:8
                Repeater {
                    model:[1,2,3]
                    delegate:Design.DialogAction {
                        required property int modelData
                        primary:root.outlet===modelData
                        text:root.outletLabel(modelData)
                        onClicked:{root.resetPreview();root.outlet=modelData}
                    }
                }
            }
            Copy {visible:!!root.trigger;text:Design.UiText.get("出口选择");font.weight:Font.Medium;color:Design.Theme.text}
            Design.DialogAction {
                visible:!!root.trigger
                primary:root.documentEnabled
                text:(root.documentEnabled ? "✓ " : "") + Design.UiText.get("生成文档")
                onClicked:{root.resetPreview();root.documentEnabled=!root.documentEnabled}
            }
            Flow {
                visible:!!root.trigger; Layout.fillWidth:true; Layout.preferredHeight:implicitHeight; spacing:8
                Design.DialogAction {
                    primary:!root.destination
                    text:Design.UiText.get("不额外投递")
                    onClicked:{root.resetPreview();root.destination=""}
                }
                Repeater {
                    model:root.targets
                    delegate:Design.DialogAction {
                        required property var modelData
                        width:Math.min(implicitWidth,root.availableWidth - 16)
                        text:root.targetTitle(modelData)
                        primary:root.destination===modelData.key
                        onClicked:{root.resetPreview();root.destination=modelData.key}
                    }
                }
            }
            Copy {visible:!!root.trigger && !root.targets.length;text:Design.UiText.get("内部任务和下游流程需启用委派入口，回复来源和外部动作需预先授权目标。")}
            Copy {visible:!!root.destination && !root.chosen;text:Design.UiText.get("目标已失效");color:Design.Theme.warning}
            Copy {visible:!!root.latest;text:Design.UiText.get("最近投递") + " · " + (root.latest?.externalId || "") + "\n" + (root.latest?.delivery.detail || "")}
            Copy {text:Design.UiText.get("失败与幂等");font.weight:Font.Medium;color:Design.Theme.text}
            Copy {text:Design.UiText.get("失败保留原运行与原因。相同来源事件不重复执行，结果未知时先人工核对。")}
        }
        Copy {visible:!!text;text:root.preview;color:Design.Theme.text}
        Copy {visible:!!text;text:Design.UiText.error(root.feedback);color:Design.Theme.accent}
        RowLayout {
            Design.DialogAction {
                visible: !root.policy || root.editingTiming
                enabled: root.runtime.writable && (root.policy ? !!root.graph.graph : !!root.trigger)
                text:Design.UiText.get(!root.preview ? "校验并预览" : root.policy ? "确认保存草稿" : "确认保存出口")
                primary:true
                onClicked:root.check(!!root.preview)
            }
            Design.DialogAction {quiet:true;text:Design.UiText.get("重新读取");onClicked:root.load()}
        }
    }
}
