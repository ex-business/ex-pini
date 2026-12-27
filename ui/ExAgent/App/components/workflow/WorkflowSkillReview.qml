pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "WorkflowGraph.js" as Graph

Design.WorkbenchDialog {
    id: panel
    required property var runtime
    required property string projectId
    signal confirmed(var review)
    enum Mode { Publish, LoadDraft, Launch, Inspect }
    property int mode: WorkflowSkillReview.Inspect
    property var input: ({})
    property var preview: ({})
    property var recommendations: ({})
    property string changes: ""
    property string issue: ""
    property string project: ""
    readonly property bool publishing: mode === WorkflowSkillReview.Publish
    readonly property bool inspecting: mode === WorkflowSkillReview.Inspect
    readonly property bool loading: mode === WorkflowSkillReview.LoadDraft
    readonly property var problems: preview.errors || []
    readonly property int pending: preview.pending || 0
    onProjectIdChanged: if (visible) close()
    function begin(action, request, diff) {
        project = projectId
        mode = action
        changes = diff || ""
        recommendations = Graph.copy(request.choices || {})
        input = Graph.copy(request)
        refresh()
        body.contentItem.contentY = 0
        open()
    }
    function refresh() {
        issue = ""
        preview = runtime.workflowSkillReview(project, input)
    }
    function choose(key, value) {
        const copy = Graph.copy(input)
        if (!copy.choices) copy.choices = {}
        if (value) copy.choices[key] = value
        else delete copy.choices[key]
        input = copy
        const y = body.contentItem.contentY
        refresh()
        Qt.callLater(function() { body.contentItem.contentY = Math.min(y, Math.max(0, body.contentHeight-body.availableHeight)) })
    }
    function inspect(record) {
        project = projectId
        mode = WorkflowSkillReview.Inspect
        issue = ""
        changes = "按派发顺序列出实际注入。证据仅代表任务保存了验收文件或回执，不能证明每项技能都被采用。"
        preview = {version:record.version, nodes:(record.skillRecords || []).map(function(r) {
            const node = record.graph.nodes.find(n => n.id === r.node)
            const snapshot = record.snapshots?.[r.node]
            return {model:snapshot?.model, effort:snapshot?.batch?.effort, manual:!!node?.effort,
                name:(node?.name || r.node) + "  ·  " + r.task.slice(0,8),
                message:"已绑定  " + ((r.boundRefs || []).map(s => s.id).join("、") || "无") + "\n" +
                  (r.submitted ? "已注入  " + ((r.injectedRefs || []).map(s=>s.id+" · v"+s.version+" · "+s.digest).join("\n") || r.injected.join("、") || "无") : "尚无成功派发记录") +
                  (r.skipped.length ? "\n跳过可选技能  " + r.skipped.join("、") : "") +
                  (r.skillChecks ? "\n独立复验引用  " + r.reviewTask.slice(0,8) + "\n" +
                    Object.keys(r.skillChecks).map(s => s+" · 检查项 "+r.skillChecks[s]).join("\n") : "\n暂无逐项技能引用") +
                  "\n产出有证据  " + (r.evidence ? "有" : "未记录") }
        })}
        body.contentItem.contentY = 0
        open()
    }
    parent: Overlay.overlay
    centered: true
    modal: true
    preferredHeight: 690
    width: Math.min(820, parent ? parent.width - 36 : 820)
    title: (inspecting ? "任务注入与证据" : publishing ? "确认发布与技能差异" : loading ? "预览版本差异" : "启动前核对输入") +
           (preview.version ? "  ·  V" + preview.version : "")
    component Note: Label {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        wrapMode: Text.WrapAnywhere
        color: Design.Theme.secondary
        font.pixelSize: Design.Theme.bodySize
        visible: text.length > 0
    }
    contentItem: ColumnLayout {
        spacing: 12
        Note { text: panel.inspecting ? "" : "已绑定的引用按来源展示。总量含当前可用输入，依赖结果与新消息在派发时重新计算。" }
        ScrollView {
            id: body
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: availableWidth
            clip: true
            ColumnLayout {
                width: body.availableWidth - 14
                spacing: 12
                Note { text: panel.changes }
                Repeater {
                    model: panel.preview.nodes || []
                    delegate: ColumnLayout {
                        id: section
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 7
                        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
                        Note { font.pixelSize: Design.Theme.sectionSize; font.weight: Font.DemiBold; color: Design.Theme.text
                            text: section.modelData.name + (section.modelData.role ? "  ·  "+section.modelData.role : "") }
                        Note {
                            visible: !!section.modelData.model
                            text: (section.modelData.model || "") + "  ·  计划推理强度 " +
                                  (["执行器默认","低","中","高"][section.modelData.effort] || "未记录") +
                                  (section.modelData.effort ? (section.modelData.manual ? "（节点指定）" : "（自动）") : "") +
                                  (panel.inspecting ? "  ·  实际强度未确认" : "")
                        }
                        Note { text: panel.inspecting ? section.modelData.message :
                            "个人 " + (section.modelData.personal || 0) + " / 16000    预计总量 " + (section.modelData.characters || "待核对") + " / 65536" }
                        Repeater {
                            model: section.modelData.rows || []
                            delegate: Note {
                                required property var modelData
                                text: [modelData.scope,modelData.id,"v"+modelData.version,modelData.mode===2?"可选":"必需",
                                       modelData.installed?"已安装":"未找到",modelData.duplicate?"合并同一引用":"",modelData.reason].filter(Boolean).join("  ·  ")+"\nSHA-256  "+modelData.digest
                            }
                        }
                        Repeater {
                            model: section.modelData.candidates || []
                            delegate: RowLayout {
                                required property var modelData
                                id: candidate
                                Layout.fillWidth: true
                                Note {
                                    color: Design.Theme.text
                                    readonly property var c: candidate.modelData
                                    text: (c.template ? "跨模板 "+c.template.slice(0,8) : "同项目") + " V"+c.version+"  ·  "+c.from+" → "+c.to+
                                        "  ·  "+(c.previousRole || "职责未知")+" → "+(c.role || "职责未知")+
                                        (c.sameRole ? "" : "（职责变化，请复核）")+"\n"+c.pin.id+"  v"+c.pin.version+
                                        (panel.recommendations[c.key] ? "  ·  Agent 建议"+["","必需","可选","不继承"][panel.recommendations[c.key]] : "")+
                                        "  ·  原为"+(c.priorMode===2?"可选":"必需")+"\nSHA-256  "+c.pin.digest
                                }
                                Design.DialogSelect {
                                    visible: panel.publishing
                                    Layout.preferredWidth: 132
                                    model: ["待确认","设为必需","设为可选","不继承"]
                                    currentIndex: candidate.modelData.mode
                                    Accessible.name: candidate.modelData.pin.id + " 继承方式"
                                    onActivated: i => panel.choose(candidate.modelData.key, i)
                                }
                            }
                        }
                        Note { color: Design.Theme.warning; text: (section.modelData.warnings || []).join("\n") }
                        Note { color: Design.Theme.danger; text: section.modelData.error || "" }
                    }
                }
            }
        }
        Note {
            color: Design.Theme.danger
            text: panel.issue || panel.preview.error || (panel.problems.length ? panel.problems.length+" 个节点需要处理" :
                panel.pending ? (panel.publishing ? panel.pending+" 项候选需要确认" : panel.pending+" 项候选未绑定，需载入草稿并发布新版才会生效") : "")
        }
        RowLayout {
            Layout.fillWidth: true
            Design.DialogAction { visible: !panel.inspecting; text: "重新核对"; onClicked: panel.refresh() }
            Item { Layout.fillWidth: true }
            Design.DialogAction { text: panel.inspecting ? "关闭" : "取消"; onClicked: panel.close() }
            Design.DialogAction {
                visible: !panel.inspecting
                primary: true
                text: panel.publishing ? "确认发布" : panel.loading ? "载入为草稿" : "继续确认启动"
                enabled: panel.project === panel.projectId && (panel.loading || (!!panel.preview.review &&
                    !panel.problems.length && !(panel.publishing && panel.pending)))
                onClicked: panel.confirmed(panel.preview.review || {})
            }
        }
    }
}
