pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import ExAgent.Chat
import "TriggerPresentation.js" as Trigger

Pane {
    id:root
    required property QtObject controller
    required property string messageId
    property string sessionId:controller.currentSessionId
    readonly property var runtime:controller.teamRuntime
    property var preview:({})
    property var pending: null
    readonly property bool flowControl: preview.kind === 8
    readonly property bool applied: preview.state === 1
    readonly property bool canResumeDraft: applied && preview.kind === 7 &&
        preview.continuationState === 1 && preview.canResumeDraft === true
    readonly property bool triggerReceipt: applied && preview.kind === 6
    readonly property bool initialFlow: preview.draftOnly === true && preview.revision === 0
    // 新建触发器没有原值。只在确认前使用摘要，修改已有规则始终保留原值对照。
    readonly property bool triggerSummary: preview.kind === 6 && preview.state === 0 &&
        preview.revision === 0 && !expanded && allRows.every(row => row.before === "—")
    readonly property bool hidePrevious: preview.kind === 9 || triggerReceipt || initialFlow || triggerSummary
    readonly property bool compact: availableWidth < 560
    readonly property string previousTitle: Design.UiText.get(applied ? "变更前" : "当前值")
    readonly property string proposedTitle: Design.UiText.get(triggerReceipt ? "已保存值" : applied ? "变更后" : "拟修改值")
    // 回执描述该条消息产生的版本，后续编辑不会改变这段历史。
    readonly property string version: preview.revision === undefined ? "" :
        Design.UiText.get("配置版本") + " v" + preview.revision + (applied && !flowControl ? " → v" + (preview.revision + 1) : "")
    readonly property string summary: [preview.scope, version].filter(v => !!v).join("  ·  ")
    // 仅本机待确认的自主交付卡可选用宿主核对过的方案。缺少正文或摘要时保留原方案。
    readonly property var exchange: {
        const option = preview.exchange
        if (preview.kind !== 9 || preview.state !== 0 || !preview.token ||
                !option || (option.mode !== 1 && option.mode !== 2) || !option.digest ||
                !option.label || !option.detail || !option.rows?.length || !option.browserSummary)
            return null
        return option
    }
    readonly property var selectedExchange: exchangeAccess.checked ? exchange : null
    readonly property var offeredManager: selectedExchange ? selectedExchange.manager : preview.manager
    readonly property var manager: managerAccess.checked ? offeredManager : null
    readonly property var rules: manager ? runtime.previewManagerRules(managerRules.text) : ({})
    readonly property string browserSummary: (selectedExchange?.browserSummary || preview.browserSummary || "") +
        (manager ? "\n" + manager.label + "\n" + manager.detail + "\n" + (rules.error || rules.summary || "") : "")
    // 大流程先展示业务字段，纯坐标调整也必须有可读的预览。
    readonly property var allRows: selectedExchange?.rows || preview.rows || []
    readonly property var mainRows: {
        if (preview.kind === 6) return Trigger.summary(allRows)
        if (preview.kind !== 2) return allRows
        // 首次设计优先展示每个节点的名称、类型及实际分配，完整差异保留所有属性和连接。
        if (initialFlow) return allRows.filter(row => ["流程名称","提醒时间（秒）","升级时间（秒）"].includes(row.field) ||
            row.field.endsWith(" · kind") || (row.field.endsWith(" · employee") && row.after && row.after !== "—"))
        const rows = allRows.filter(row => !["x", "y"].includes(row.field.split(" · ").pop()))
        return rows.length ? rows : allRows
    }
    // 生效后只保留作用域及版本回执，完整字段仍可展开核查。
    readonly property int collapsedLimit: applied ? 0 : preview.kind === 6 ? 7 : 8
    property bool expanded: false
    signal disclosureRequested()
    function toggleDetails() {
        disclosureRequested()
        expanded = !expanded
    }
    property bool showSource: false
    readonly property bool hasProposal:Object.keys(preview).length>0
    readonly property bool formatted: preview.state === 0 || applied || (preview.state === 2 && !showSource)
    visible:hasProposal
    padding:0
    implicitHeight:visible?contentItem.implicitHeight+topPadding+bottomPadding:0
    background:Rectangle {color:Design.Theme.background}
    function refresh(){
        // 即时复核已覆盖此前的初始化和变更通知，新到达的变更仍会独立触发。
        refreshTimer.stop()
        if(runtime && sessionId && messageId){
            preview=runtime.previewConfigurationProposal(sessionId,messageId)
            if(Object.keys(preview).length===0 && runtime.triggers)preview=runtime.triggers.preview(sessionId,messageId)
        } else preview=({})
    }
    function displayedValue(row, key) {
        const value = row[key]
        if (preview.kind === 6 && !expanded) return Trigger.display(row.field, value, label => Design.UiText.get(label))
        if (row.enumLabels === 1) return Design.UiText.get(value)
        // 摘要只简化标准连线，包含其他属性或展开时完整保留协议原文。
        if (expanded || preview.kind !== 2 || row.field !== "连线与条件" || value === "—") return value
        try {
            const edges = JSON.parse(value)
            if (!Array.isArray(edges) || !edges.length || !edges.every(edge =>
                    edge && Object.keys(edge).length === 3 && typeof edge.from === "string" &&
                    typeof edge.to === "string" && typeof edge.label === "string")) return value
            return edges.map(edge => edge.from + " → " + edge.to + (edge.label ? "  ·  " + edge.label : "")).join("\n")
        } catch (error) {
            return value
        }
    }
    function fieldTitle(value){
        if (preview.kind === 6 && value === "kind") return Design.UiText.get("触发来源")
        const names={resultOutlet:"结果出口",name:"名称",description:"需求说明",acceptance:"验收标准",responsibility:"职责",skills:"技能",adapter:"执行方式",model:"模型",state:"状态",connection:"来源连接",routeMode:"会话路由",aggregationMs:"聚合窗口（毫秒）",capacity:"并行容量",schedule:"时间规则",condition:"条件规则",flowVersion:"固定流程版本",teamId:"团队",positionId:"职位",gradeId:"职级",organizationId:"组织",kind:"节点类型",employee:"数字员工",limit:"循环上限",prompt:"任务说明",join:"汇合节点",x:"水平位置",y:"垂直位置"}
        return value.split(" · ").map(v=>Design.UiText.get(names[v] || v)).join(" · ")
    }
    onFormattedChanged:if(messageId)controller.messages.setProposalPresentation(messageId,formatted)
    function resetMessage() {
        // 列表复用或切换会话时，旧消息的确认框不能跟到新消息。
        if (pending) confirmation.close()
        if (reviewLoader.item) reviewLoader.item.close()
        reviewLoader.active = false
        pending = null
        expanded = false
        showSource = false
        preview = ({})
        refreshTimer.restart()
    }
    function requestConfirmation(continueDraft = false, browser = false, resumeDraft = false) {
        if ((resumeDraft ? !canResumeDraft : preview.state !== 0) || !preview.token) return
        pending = { session: sessionId, message: messageId, token: preview.token,
                    takeover: preview.takeover === 1 && existingAccess.checked,
                    browser: browser && !!browserSummary, browserSummary: browserSummary,
                    rules: manager ? managerRules.text : "", rulesDigest: rules.digest,
                    managerDigest: browser ? manager?.digest : undefined,
                    exchange: browser ? selectedExchange?.digest : undefined,
                    continueDraft: continueDraft && !!preview.draftAfterBinding, resumeDraft: resumeDraft,
                    kind: preview.kind, actionName: preview.name, summary: summary, reconcile: preview.reconcile }
        confirmation.detail = ""
        confirmation.detailIsError = false
        if (preview.skillRequest) {
            reviewLoader.active = true
            reviewLoader.item.begin(Design.WorkflowSkillReview.Publish, preview.skillRequest,
                "请核对本次方案的节点技能。下一步仍须确认应用，当前不会发布。")
        } else confirmation.open()
    }
    function applyPending() {
        // 刷新可能更换令牌或撤销授权。只提交用户看过的快照，写入端还会重新核对版本。
        const snapshot = pending
        if (!snapshot || snapshot.session !== controller.currentSessionId ||
                snapshot.session !== sessionId || snapshot.message !== messageId ||
                (snapshot.resumeDraft ? !canResumeDraft : preview.state !== 0) || preview.token !== snapshot.token ||
                preview.kind !== snapshot.kind || preview.reconcile !== snapshot.reconcile ||
                summary !== snapshot.summary ||
                (snapshot.browser && (snapshot.rulesDigest !== rules.digest || snapshot.managerDigest !== manager?.digest || snapshot.exchange !== selectedExchange?.digest ||
                    snapshot.browserSummary !== browserSummary ||
                    snapshot.takeover !== (preview.takeover === 1 && existingAccess.checked))))
            return Design.UiText.get("方案预览已失效，请重新预览后确认。")
        // 接管与经验分别授权。只提交已勾选的摘要，岗位、技能与正文由宿主按预览令牌核对。
        const access = {localWeb: 1}
        if (snapshot.takeover) access.takeover = 1
        if (snapshot.managerDigest) {
            if (!snapshot.rulesDigest || rules.error) return rules.error || "请核对经理规则"
            access.manager = snapshot.managerDigest
            access.rules = snapshot.rules
            access.rulesDigest = snapshot.rulesDigest
        }
        if (snapshot.exchange) access.exchange = snapshot.exchange
        const result = snapshot.resumeDraft ? runtime.applyReviewedProposal(snapshot.token, {resumeDraft: 1})
            : snapshot.browser ? runtime.applyReviewedProposal(snapshot.token, access)
            : snapshot.continueDraft
            ? runtime.applyReviewedProposal(snapshot.token, {draftAfterBinding: 1})
            : snapshot.review ? runtime.applyReviewedProposal(snapshot.token, snapshot.review)
                                           : snapshot.kind === 6 ? runtime.triggers.apply(snapshot.token)
                                           : runtime.applyConfigurationProposal(snapshot.token)
        // 桌面断连时 RPC 可返回空映射。不能把缺少业务回执当成绑定、续接或启动成功。
        if ((snapshot.kind === 7 || snapshot.browser) && !result?.error && result?.state !== 1)
            return Design.UiText.get("未收到确认结果，请重新连接后核对原会话和批次，勿重复提交。")
        return result.error ? Design.UiText.error(result.error) : ""
    }
    onSessionIdChanged: resetMessage()
    onMessageIdChanged: resetMessage()
    Component.onCompleted:refresh()
    // 路由独立保存时不一定触发团队刷新。合并来源事件，及时撤下过期确认入口。
    Connections {
        target: root.runtime?.triggers ?? null
        enabled: root.preview.kind === 6 && root.preview.state === 0
        function onChanged() { if (!refreshTimer.running) refreshTimer.start() }
    }
    Connections {target:root.controller.teamRuntime;function onChanged(){if (!refreshTimer.running) refreshTimer.start()}}
    Connections {
        target: root.controller.agent
        function onChanged() {
            if (!root.controller.agent.busy && !refreshTimer.running) refreshTimer.start()
        }
        function onRunEnded(session, run, state, title) {
            // 完整消息可能早于执行器释放会话到达，结束信号后再按当前消息核对一次。
            if (session === root.sessionId) {
                refreshTimer.stop()
                Qt.callLater(root.refresh)
            }
        }
    }
    Timer {id:refreshTimer;interval:160;onTriggered:root.refresh()}
    // 表头和正文共用一套列宽。窄窗在每个值上方重复标题，防止把当前值当成修改结果。
    component ValueCell: ColumnLayout {
        id: cell
        required property string caption
        required property string value
        required property bool proposed
        property alias truncated: body.truncated
        spacing: 3
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.preferredWidth: 1
        Layout.alignment: Qt.AlignTop
        Design.InterfaceLabel {
            visible: root.compact
            text: cell.caption
            color: Design.Theme.secondary
            font.pixelSize: Design.Theme.captionSize
        }
        Design.InterfaceLabel {
            id: body
            Layout.minimumWidth: 0
            Layout.fillWidth: true
            text: cell.value || "—"
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: cell.proposed ? Design.Theme.accent : Design.Theme.text
            font.pixelSize: Design.Theme.bodySize
            maximumLineCount: root.expanded ? 2147483647 : 5
            elide: Text.ElideRight
        }
    }
    component FieldCell: Design.InterfaceLabel {
        Layout.preferredWidth: root.compact ? -1 : (root.availableWidth - 32) * 0.24
        Layout.minimumWidth: 0
        Layout.fillWidth: root.compact
        Layout.alignment: Qt.AlignTop
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        font.pixelSize: Design.Theme.captionSize
        color: Design.Theme.secondary
    }
    component DifferenceRow: ColumnLayout {
        id: entry
        required property var modelData
        readonly property bool truncated: previous.truncated || proposed.truncated
        Layout.fillWidth: true
        spacing: 8
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
        GridLayout {
            Layout.fillWidth: true
            columns: root.compact ? 1 : root.hidePrevious ? 2 : 3
            columnSpacing: 16
            rowSpacing: 6
            FieldCell {
                text: root.initialFlow && !root.expanded && entry.modelData.field.endsWith(" · kind")
                      ? entry.modelData.field.slice(0, -7) : root.fieldTitle(entry.modelData.field)
                font.weight: Font.Medium
                color: Design.Theme.text
            }
            ValueCell {
                id: previous
                // 触发器通过当前配置识别已应用状态，没有原值快照。
                visible: !root.hidePrevious
                caption: root.previousTitle
                proposed: false
                value: root.displayedValue(entry.modelData, "before")
            }
            ValueCell {
                id: proposed
                caption: root.proposedTitle
                proposed: true
                value: root.displayedValue(entry.modelData, "after")
            }
        }
    }
    contentItem:ColumnLayout {
        spacing: 12
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Design.Icon { name: root.applied ? "check" : "file"; implicitWidth: 16; implicitHeight: 16 }
            Design.InterfaceLabel {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: Design.UiText.get(root.triggerReceipt ? "触发配置已保存" : root.preview.kind === 7 ? (root.applied ? "项目绑定已保存" : "团队与流程建议") : root.applied ? "方案已应用" : root.preview.state === 2 ? "配置方案不可用" : "配置变更预览")
                font.pixelSize: Design.Theme.bodySize
                font.weight: Font.Medium
                color: Design.Theme.text
                wrapMode: Text.Wrap
            }
            Design.InterfaceLabel {
                visible: root.preview.state === 0
                text: Design.UiText.get(root.preview.reconcile === 1 ? "待核对回执" : "尚未生效")
                font.pixelSize: Design.Theme.captionSize
                color: Design.Theme.accent
            }
        }
        FieldCell { visible: !!text; Layout.fillWidth: true; text: root.summary }
        Design.DialogCheckBox {
            id: managerAccess
            Layout.fillWidth: true
            visible: !!root.offeredManager
            readonly property string scopeKey: JSON.stringify([root.preview.token, root.offeredManager?.digest, root.selectedExchange?.digest])
            onScopeKeyChanged: checked = false
            enabled: !root.offeredManager?.error
            text: root.offeredManager?.error || root.offeredManager?.label || ""
            onToggled: root.disclosureRequested()
        }
        ColumnLayout {
            id: managerOptions
            visible: !!root.manager
            Layout.fillWidth: true
            spacing: 6
            readonly property var labels: ["", "设计先独立评审", "无依赖任务并行", "按顺序执行",
                "验收缺证先补验", "业务冲突先问我", "风险优先", "交期优先", "演示细节由经理定"]
            readonly property var advice: root.manager?.advice || []
            function selected(code) {
                return (root.rules.rows || []).some(row => row.action === code)
            }
            // 保留手写的同义句，仅替换互斥项；解析失败时不覆盖原文。
            function update(codes) {
                const opposite = {2:3, 3:2, 6:7, 7:6}
                let parts = (root.rules.rows || []).filter(row =>
                    !codes.includes(row.action) && !codes.includes(opposite[row.action])).map(row => row.source)
                for (const code of codes)
                    if (codes.length > 1 || !selected(code)) parts.push(labels[code])
                managerRules.text = parts.length ? parts.join("。") + "。" : ""
            }
            Flow {
                Layout.fillWidth: true
                spacing: 6
                Button {
                    visible: managerOptions.advice.length === 2
                    enabled: !root.rules.error
                    text: visible ? "采用 AI 推荐 · " + managerOptions.labels[managerOptions.advice[0]]
                        + " · " + managerOptions.labels[managerOptions.advice[1]] : ""
                    onClicked: managerOptions.update(managerOptions.advice)
                }
                Button {
                    text: "恢复默认规则"
                    onClicked: managerRules.text = root.offeredManager.rules
                }
            }
            Flow {
                Layout.fillWidth: true
                spacing: 8
                Repeater {
                    model: [2,3,6,7,1,4,5,8]
                    delegate: Design.DialogCheckBox {
                        required property int modelData
                        text: managerOptions.labels[modelData]
                        enabled: !root.rules.error || !managerRules.text.trim()
                        checked: managerOptions.selected(modelData)
                        onToggled: managerOptions.update([modelData])
                    }
                }
            }
            FieldCell {
                Layout.fillWidth: true
                text: root.rules.error || "仅本批生效，启动前请核对经理、执行顺序和权限。"
            }
        }
        TextArea {
            id: managerRules
            visible: !!root.manager
            Layout.fillWidth: true
            Accessible.name: Design.UiText.get("本批统筹规则")
            textFormat: TextEdit.PlainText
            wrapMode: TextEdit.Wrap
            font.pixelSize: Design.Theme.bodySize
            property string scope: managerAccess.scopeKey
            onScopeChanged: text = root.offeredManager?.rules || ""
            Component.onCompleted: text = root.offeredManager?.rules || ""
        }
        ColumnLayout {
            visible: !!root.exchange
            Layout.fillWidth: true
            spacing: 4
            Design.DialogCheckBox {
                id: exchangeAccess
                readonly property string scopeKey: JSON.stringify([root.sessionId, root.messageId,
                    root.preview.token, root.exchange?.digest, root.exchange?.browserSummary])
                onScopeKeyChanged: checked = false
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: root.exchange?.label || ""
                font.pixelSize: Design.Theme.bodySize
                onToggled: root.disclosureRequested()
            }
            Design.InterfaceLabel {
                visible: !!root.selectedExchange
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.leftMargin: exchangeAccess.indicator.width + exchangeAccess.spacing
                text: root.selectedExchange?.detail || ""
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                font.pixelSize: Design.Theme.captionSize
                color: Design.Theme.secondary
            }
        }
        Repeater {
            model: root.applied && !root.expanded ? [] : (root.preview.nodeContext || []).slice(0,root.expanded ? undefined : 1)
            delegate: Design.InterfaceLabel {
                required property var modelData
                Layout.fillWidth:true
                textFormat:Text.PlainText;wrapMode:Text.Wrap
                font.pixelSize:Design.Theme.bodySize;color:Design.Theme.text
                text: {
                    const n=modelData
                    if(n.matches>1)return n.node+" · "+Design.UiText.get("存在多个任职，请先核对执行员工。")
                    const skills=n.skills.map(s=>[s.scope,s.id,s.version,s.conflict?"版本冲突":""].filter(Boolean).join(" · ")).join(" / ")
                    return [n.node,n.member,n.position,n.model].filter(Boolean).join(" · ")
                        + "\n默认技能 · " + (n.skillsUnavailable ? "配置读取不完整，请刷新核对" : skills || "无")
                        + "\n节点技能需在发布预检中单独确认"
                        + "\n" + Design.UiText.get("输入与产出") + " · " + (n.inputs || Design.UiText.get("流程目标"))
                        + " → " + n.node + " → " + (n.outputs || Design.UiText.get("节点成果"))
                        + "\n" + Design.UiText.get("沿用项目授权与任职能力，确认不会扩大权限。")
                }
            }
        }
        Design.DialogAction {
            visible:!root.applied && (root.preview.nodeContext || []).length>1
            quiet:true;text:Design.UiText.get(root.expanded ? "收起节点属性" : "全部节点属性")
            onClicked: root.toggleDetails()
        }
        RowLayout {
            visible: !root.compact && differences.count > 0 && !root.triggerSummary
            Layout.fillWidth: true
            spacing: 16
            FieldCell { text: Design.UiText.get("字段") }
            FieldCell { visible: !root.hidePrevious; Layout.fillWidth: true; Layout.preferredWidth: 1; text: root.previousTitle }
            FieldCell { Layout.fillWidth: true; Layout.preferredWidth: 1; text: root.proposedTitle }
        }
        GridLayout {
            Layout.fillWidth: true
            visible: root.triggerSummary
            columns: 1
            rowSpacing: 8
            columnSpacing: 16
            // 名称在范围栏显示，其他字段全部可查，包括授权、版本和结果读取范围。
            Repeater {
                model: root.triggerSummary ? root.mainRows.filter(r => r.field !== "name") : []
                delegate: GridLayout {
                    columns: root.availableWidth < 410 ? 1 : 2
                    columnSpacing: 12
                    id: triggerField
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 1
                    Layout.alignment: Qt.AlignTop
                    rowSpacing: 5
                    Design.InterfaceLabel {
                        Layout.preferredWidth: root.availableWidth < 410 ? root.availableWidth : 150
                        Layout.minimumWidth: 0
                        text: root.fieldTitle(triggerField.modelData.field)
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Design.Theme.secondary
                        font.pixelSize: Design.Theme.captionSize
                    }
                    Design.InterfaceLabel {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: root.displayedValue(triggerField.modelData, "after")
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Design.Theme.text
                        font.pixelSize: Design.Theme.bodySize
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.columnSpan: triggerField.columns
                        implicitHeight: 1
                        color: Design.Theme.divider
                    }
                }
            }
        }
        Repeater {
            id: differences
            model: root.triggerSummary ? [] : root.expanded ? root.allRows : root.mainRows.slice(0, root.collapsedLimit)
            delegate: DifferenceRow {}
        }
        Design.DialogAction {
            visible: {
                if (root.applied && (root.preview.nodeContext || []).length) return true
                if (root.browserSummary) return true
                if (root.expanded && differences.count) return true
                if (root.allRows.length > differences.count ||
                        (root.preview.kind === 6 && root.allRows.length > 0) || (root.preview.kind === 2 && root.allRows.some(row => row.field === "连线与条件"))) return true
                for (let i = 0; i < differences.count; ++i)
                    if ((differences.itemAt(i) as DifferenceRow)?.truncated) return true
                return false
            }
            quiet: true
            text: Design.UiText.get(root.expanded ? "收起差异" : "展开完整差异")
            onClicked: root.toggleDetails()
        }
        Design.InterfaceLabel {
            visible: !!root.browserSummary
            Layout.fillWidth: true
            text: root.browserSummary + (root.expanded && root.preview.browserSteps ? "\n" + root.preview.browserSteps : "")
            color: Design.Theme.secondary
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font.pixelSize: Design.Theme.captionSize
        }
        // 单独征得已有目录授权，预览范围改变时不沿用上次勾选。
        CheckBox {
            id: existingAccess
            readonly property string scopeKey: JSON.stringify([root.sessionId, root.messageId,
                root.browserSummary, root.selectedExchange?.digest])
            onScopeKeyChanged: checked = false
            visible: root.preview.takeover === 1
            Layout.fillWidth: true
            text: Design.UiText.get("允许按上述范围访问已有工作区")
            font.pixelSize: Design.Theme.captionSize
        }
        Design.InterfaceLabel {visible:root.preview.state===0;Layout.fillWidth:true;text:Design.UiText.get(root.preview.recovering===1?"仅续接原批次，保留已有团队和会话。":root.selectedExchange?.mode===2?"确认复用所列团队和经验，绑定本项目流程并启动交付。":root.preview.kind===9?"一次确认建队、绑定流程并启动本批交付。":root.preview.launchOnly===1?"沿用已保存的需求正文，确认本批交接副本和离线取证后启动。":root.browserSummary?"可以仅保存草稿。启动交付需另行确认本批交接副本和离线取证。":root.flowControl?"仅操作所列批次，不修改需求版本。":root.preview.launch?"确认后保存需求并启动所列流程，将使用模型额度。":root.preview.draftAfterBinding===1?"确认后由 Pini 接着整理需求草稿，不派发任务。":root.preview.kind===7?"仅更新本项目的团队和流程引用，不授予执行权限。":root.preview.kind===6?"新触发器先保存草稿；启用需另行确认，原运行继续使用固定规则。":root.preview.kind===5?"仅保存明确范围的员工技能与记忆；不扩大权限，不修改已有任务。":root.preview.draftOnly?"仅保存流程草稿，不发布、不启动执行。":root.preview.kind===2?"确认后保存为新流程版本；正在执行的批次继续使用原版本。":root.preview.kind>=3?"确认后保存需求草稿；保留当前会话，不自动启动任务。":"仅调整当前团队，不扩大项目权限；模型变更后需在任职配置中重新绑定，原回合不切换。");wrapMode:Text.Wrap;font.pixelSize:Design.Theme.captionSize;color:Design.Theme.secondary}
        Design.InterfaceLabel {
            visible: !!text
            Layout.fillWidth: true
            text: root.preview.defaultRouteIssue ? Design.UiText.get("启动前还需处理") + " · " + root.preview.defaultRouteIssue : ""
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            font.pixelSize: Design.Theme.captionSize
            color: Design.Theme.warning
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true
            visible: root.applied && !!root.preview.continuationState
            text: Design.UiText.get(root.preview.continuationState === 2
                  ? "草稿续接结果待核对。请查看原会话和运行记录，未自动重发。"
                  : root.preview.continuationState === 3
                  ? "草稿整理请求已提交，请在原会话查看结果。"
                  : root.canResumeDraft ? "绑定已保存，草稿整理尚未发送。"
                  : "草稿整理尚未发送。请核对当前会话和绑定，按最新需求继续。")
            color: root.preview.continuationState === 2 ? Design.Theme.warning : Design.Theme.secondary
            font.pixelSize: Design.Theme.captionSize
            wrapMode: Text.Wrap
        }
        Design.InterfaceLabel {visible:!!root.preview.error;Layout.fillWidth:true;text:Design.UiText.error(root.preview.error || "");textFormat:Text.PlainText;wrapMode:Text.Wrap;font.pixelSize:Design.Theme.bodySize;color:Design.Theme.warning}
        RowLayout {
            Layout.fillWidth:true
            Design.DialogAction {
                visible: root.canResumeDraft
                enabled: !root.controller.agent.busy && !!root.preview.token
                primary: true
                text: Design.UiText.get("继续整理草稿")
                onClicked: root.requestConfirmation(false, false, true)
            }
            Design.DialogAction {
                visible: !!root.browserSummary
                enabled: (!root.manager || !!root.rules.digest) && (root.preview.takeover !== 1 || existingAccess.checked)
                primary: true
                text: Design.UiText.get(root.preview.recovering === 1 ? "核对并续接" : root.preview.kind === 9 ? "核对团队并启动" : "启动本地交付")
                onClicked: root.requestConfirmation(false, true)
            }
            Design.DialogAction {
                visible:root.preview.state===0 && root.preview.launchOnly!==1;primary:!root.browserSummary
                text:Design.UiText.get(root.preview.reconcile===1?"核对并完成":root.preview.launch?"确认并启动":root.preview.kind===7?"确认绑定":root.browserSummary?"仅保存草稿":root.preview.kind===4?"确认并创建需求":root.preview.draftOnly?"保存流程草稿":root.preview.kind===2?"确认并保存新版本":"确认并应用方案")
                onClicked: root.requestConfirmation(root.preview.draftAfterBinding === 1)
            }
            Design.DialogAction {
                visible: root.preview.state === 0 && root.preview.draftAfterBinding === 1
                quiet: true
                text: Design.UiText.get("仅保存绑定")
                onClicked: root.requestConfirmation(false)
            }
            Design.DialogAction {
                visible: root.preview.state === 0 && root.preview.draftAfterBinding === 2
                quiet: true
                text: Design.UiText.get("绑定并整理草稿")
                onClicked: root.requestConfirmation(true)
            }
            Design.DialogAction {visible:root.preview.state===2;quiet:true;text:Design.UiText.get("重新检查方案");onClicked:root.refresh()}
            Design.DialogAction {
                visible: root.preview.state === 2
                quiet: true
                text: Design.UiText.get(root.showSource ? "收起原文" : "查看原文")
                onClicked: root.showSource = !root.showSource
            }
            Item {Layout.fillWidth:true}
        }
    }
    // 按需创建，避免每条历史消息都构造完整预检窗口。
    Loader {
        id: reviewLoader
        active: false
        sourceComponent: Component {
            Design.WorkflowSkillReview {
                id: check
                runtime: root.runtime
                projectId: root.preview.skillProject || ""
                onConfirmed: review => {
                    if (!root.pending || root.preview.token !== root.pending.token) {
                        check.issue = "会话或配置已变化，请关闭后重新核对。"
                        return
                    }
                    root.pending = Object.assign({}, root.pending, {review:review})
                    check.close()
                    confirmation.open()
                }
            }
        }
    }
    Design.WorkbenchConfirmDialog {
        id:confirmation
        title:Design.UiText.get(root.pending?.resumeDraft ? "继续整理需求草稿" : root.pending?.browser ? "确认本批本地交付" : root.pending?.continueDraft ? "确认绑定并整理需求" : "确认应用方案")
        message:Design.UiText.get(root.pending?.resumeDraft ? "沿用已保存的绑定和原讨论，只读整理一次需求草稿。将使用模型额度，不重新绑定、不保存需求或启动交付。" : root.pending?.browser ? "保存需求并使用模型额度启动所列团队。允许宿主在本批目录保存交接副本、离线操作浏览器并保留截图，仅本地交付，最终由你签收。" : root.pending?.continueDraft ? "保存团队与默认流程后，Pini 将在当前会话继续一次只读分析，使用模型额度生成草稿。不会保存需求、启动任务或更改权限。" : root.flowControl ? "确认对当前批次执行此操作？" : root.preview.launch?"确认保存需求并启动所列流程？将使用模型额度。":"仅应用上方已预览的变更，不启动执行，也不修改当前运行批次。")
        contextText: root.pending?.browser ? root.pending.browserSummary : (root.flowControl ? (root.pending?.actionName || "") + " · " : "") + (root.pending?.summary || "")
        primaryText: Design.UiText.get(detailIsError ? "返回会话" : root.pending?.resumeDraft ? "确认继续" : root.pending?.browser ? "确认并启动" : root.pending?.continueDraft ? "确认绑定" : root.preview.launch?"确认并启动":"确认应用")
        onClosed: root.pending = null
        onPrimaryRequested: {
            // 失败后先回到消息核对原因，不能从旧弹框反复提交。
            if (detailIsError) {
                close()
                return
            }
            const error = root.applyPending()
            if (error) {
                detail = error
                detailIsError = true
            } else close()
            root.refresh()
        }
    }
}
