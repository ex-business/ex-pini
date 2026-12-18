pragma ComponentBehavior: Bound
import QtQuick
import "EvidenceReceipt.js" as Evidence
import QtQuick.Controls
import "WorkflowGraph.js" as Graph
import QtQuick.Layouts
import ExAgent.App as Design

// 任务回报是交付记录的只读投影，不写入用户消息，也不进入下一轮模型上下文。
ColumnLayout {
    id: feed
    required property var delivery
    spacing: compact ? 16 : 30
    property bool compact: false
    readonly property var candidates: delivery.rows.filter(t => t.report === 1 && t.hasRun === 1)
        .sort((a,b) => String(b.updatedAt || "").localeCompare(String(a.updatedAt || "")))
    readonly property bool readable: visible && delivery.observing &&
        delivery.controller.currentProjectId === delivery.projectId && !!delivery.batch.id
    property var reports: []
    Design.EvidenceRunDialog {
        id: supplementDialog
        runtime: feed.delivery.runtime
        projectId: feed.delivery.projectId
        onLaunched: run => feed.delivery.refresh()
    }
    Connections {
        target: feed.delivery
        function onIdentityChanged() { supplementDialog.close(); feed.offset = 0; feed.reportIndex = 0 }
    }
    property int offset: 0
    property int reportIndex: 0
    // 先校验权限再计数。每次最多查五条，未读满时可按页继续，不扫描整个批次。
    function refresh() {
        if (!readable) { reports = []; return }
        const result = []
        for (const task of candidates.slice(offset,offset+5)) {
            if (delivery.runtime.employeeDocumentVersions(task.member,task.id).some(v => v.id === task.id))
                result.unshift(task)

        }
        if (compact) result.reverse()
        if (JSON.stringify(result) !== JSON.stringify(reports)) {
            reportIndex = 0
            reports = result
        }
    }
    onCandidatesChanged: {
        if (offset >= candidates.length) offset = 0
        Qt.callLater(refresh)
    }
    onOffsetChanged: { reportIndex = 0; refresh() }
    onReadableChanged: if (!readable) reports = []; else Qt.callLater(refresh)
    Component.onCompleted: refresh()
    Timer { interval: 2000; repeat: true; running: feed.readable && feed.candidates.length > 0; onTriggered: feed.refresh() }
    // 只取原文中的短段落，省略 Markdown 标题和代码，不能从“完成”推断验证通过。
    function excerpt(source) {
        const lines = source.slice(0,4096).split(/\r?\n/)
        let code = false
        let first = ""
        for (const raw of lines) {
            const s = raw.trim()
            if (/^(```|~~~)/.test(s)) { code = !code; continue }
            if (code || !s || /^(#|\||【|!\[|[-*] |>|<)/.test(s)) continue
            if (!first) first = s
            if (!/^(我会|我将|我先|接下来|I will|I'll)/.test(s)) { first = s; break }
        }
        // 摘录按纯文本展示，链接只保留标题。阅读器、复制及文件校验仍使用原文。
        first = first.replace(/\[([^\]]+)\]\([^)]*\)/g,"$1")
                     .replace(/\*\*([^*]+)\*\*/g,"$1").replace(/\x60([^\x60]+)\x60/g,"$1")
        return first.length > 108 ? first.slice(0,108) + "…" : first
    }

    ItemDelegate {
        id: goal
        visible: !!feed.delivery.goal
        Layout.alignment: Qt.AlignRight
        Layout.maximumWidth: Math.min(436,feed.width * 0.86)
        horizontalPadding: 16
        verticalPadding: 12
        Accessible.role: Accessible.Button
        Accessible.name: Design.UiText.get("项目目标") + " · " + original.text
        contentItem: Design.InterfaceLabel {
            id: original
            text: {
                // 展示连续的目标摘要，换行和省略由真实可用宽度决定；点击仍读取原文。
                const goalText = feed.delivery.goal.trim()
                return goalText.length > 512 ? goalText.slice(0,512) + "…" : goalText
            }
            maximumLineCount: 3; wrapMode: Text.Wrap; elide: Text.ElideRight
            textFormat: Text.PlainText; color: Design.Theme.text
            font.pixelSize: 13; lineHeightMode: Text.FixedHeight; lineHeight: 22
        }
        background: Rectangle {
            radius: Design.Theme.messageRadius
            color: goal.hovered ? Design.Theme.hover : Design.Theme.sidebar
            border.color: goal.visualFocus ? Design.Theme.accent : "transparent"
        }
        onClicked: feed.delivery.goalRequested()
    }
    Repeater {
        model: !feed.readable ? [] : feed.compact ? feed.reports.slice(feed.reportIndex, feed.reportIndex+1) : feed.reports
        delegate: ColumnLayout {
            id: row
            required property int index
            required property var modelData
            readonly property string role: feed.delivery.role(modelData)
            readonly property string employee: feed.delivery.name(modelData)
            property var receipt: null
            property var verification: ({})
            // 子批次结束后原任务本身不变，单独刷新原卡片的缺项，不重建消息流。
            readonly property string followups: JSON.stringify(feed.delivery.batch.supplements || [])
            onFollowupsChanged: Qt.callLater(reload)
            property string quote: ""
            property int files: 0
            property bool allowed: false
            spacing: 10
            Layout.fillWidth: true
            // 只保存授权后的短摘录；切离项目或撤权时不得保留上一位员工的正文。
            function reload() {
                const d = feed.delivery
                const source = feed.readable ? d.runtime.workflowGraphTaskDetails(d.batch.id,modelData.id) : null
                const doc = source?.document
                allowed = !!doc?.digest && doc.id === modelData.id &&
                    source.task?.memberId === modelData.member && source.task?.project === d.projectId
                receipt = allowed ? Evidence.read(doc.source) : null
                verification = allowed ? (source.verification || {}) : ({})
                quote = allowed ? feed.excerpt(receipt ? receipt.summary : (doc.source || "")) : ""
                files = allowed ? (doc.outputs?.items?.length || 0) : 0
            }
            Component.onCompleted: reload()
            // 文档失效时隐藏该条汇报，不泄露员工及文档内容。
            visible: allowed
            ItemDelegate {
                id: author
                visible: row.allowed
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: 30; padding: 0
                Accessible.role: Accessible.Button
                Accessible.name: [Design.UiText.get("打开员工会话"), row.employee, row.modelData.title].join(" · ")
                background: Rectangle { radius: Design.Theme.controlRadius; color: author.hovered || author.visualFocus ? Design.Theme.hover : "transparent" }
                contentItem: RowLayout {
                    spacing: 10
                    Rectangle {
                        implicitWidth: 24; implicitHeight: 24; radius: 12
                        color: Design.Theme.selected
                        Design.DefaultAvatar { anchors.fill: parent; identity: row.employee || "AI" }
                    }
                    Design.InterfaceLabel { text: "AI"; font.pixelSize: 12; color: Design.Theme.accent }
                    Design.InterfaceLabel {
                        text: row.employee; font.pixelSize: 13; font.weight: Font.Medium
                        Layout.maximumWidth: Math.max(48,feed.width*0.28)
                        textFormat: Text.PlainText; elide: Text.ElideRight; color: Design.Theme.text
                    }
                    Design.InterfaceLabel {
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        Layout.leftMargin: 10
                        text: row.role; font.pixelSize: 12; color: Design.Theme.secondary
                        textFormat: Text.PlainText; elide: Text.ElideRight
                    }
                }
                onClicked: feed.delivery.inspect(row.modelData.id,false)
            }
            Design.InterfaceLabel {
                Layout.leftMargin: 36; Layout.fillWidth: true; Layout.minimumWidth: 0
                text: row.quote; visible: !!text; textFormat: Text.PlainText
                font.pixelSize: 13; lineHeightMode: Text.FixedHeight; lineHeight: 22
                color: Design.Theme.text; maximumLineCount: 2; elide: Text.ElideRight; wrapMode: Text.Wrap
            }
            ItemDelegate {
                id: artifact
                // 普通成果用行内入口，最后一份保留文件卡片。所有入口仍按原任务读取。
                readonly property bool card: feed.compact || feed.delivery.selectedTask === row.modelData.id ||
                    row.modelData.id === feed.reports[feed.reports.length-1]?.id
                Layout.fillWidth: card; Layout.minimumWidth: 0; Layout.leftMargin: 36
                Layout.maximumWidth: Math.max(0,feed.width - 36)
                implicitHeight: card ? 60 : 28; horizontalPadding: card ? 12 : 0; verticalPadding: 4
                visible: row.allowed
                highlighted: feed.delivery.selectedTask === row.modelData.id
                Accessible.role: Accessible.Button
                Accessible.name: Design.UiText.get("查看成果") + " · " + row.modelData.title
                contentItem: RowLayout {
                    spacing: 10
                    Design.Icon { visible: artifact.card; name: "file"; color: artifact.highlighted ? Design.Theme.accent : Design.Theme.secondary }
                    Design.InterfaceLabel {
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        text: artifact.card ? feed.delivery.taskLabel(row.modelData)
                            : Design.UiText.format("查看%1",[feed.delivery.taskLabel(row.modelData)])
                        textFormat: Text.PlainText; elide: Text.ElideRight
                        font.pixelSize: 13; color: artifact.card ? Design.Theme.text : Design.Theme.accent
                    }
                    Design.InterfaceLabel {
                        text: Design.UiText.format("交付文件 %1",[row.files])
                        visible: artifact.card && row.files > 0 && artifact.width > 300
                        font.pixelSize: 12; color: Design.Theme.secondary
                    }
                    Design.Icon { name: "right"; color: artifact.card ? Design.Theme.secondary : Design.Theme.accent }
                }
                background: Rectangle {
                    radius: Design.Theme.messageRadius; border.color: artifact.highlighted || artifact.visualFocus ? Design.Theme.accent : artifact.card ? Design.Theme.border : "transparent"
                    color: artifact.highlighted ? Design.Theme.selected : artifact.hovered ? Design.Theme.hover : Design.Theme.background
                }
                onClicked: feed.delivery.inspect(row.modelData.id,true)
            }
            Design.DeliveryEvidence {
                Layout.leftMargin: 36; Layout.fillWidth: true; Layout.minimumWidth: 0
                visible: row.allowed && (artifact.card || !!row.receipt)
                delivery: feed.delivery
                task: row.modelData
                evidence: row.receipt
                verification: row.verification
                onSupplement: {
                    const d = feed.delivery
                    supplementDialog.show({workflow:d.batch.id,id:row.modelData.id,title:d.taskLabel(row.modelData),
                        sourceLabel:d.sourceLabel, missing:row.verification.missing || row.receipt.missing, pin:row.verification.version || ""})
                }
            }
        }
    }
    // 仅展示本批次人工节点的真实通过事件。查看记录不重复提交决定。
    ColumnLayout {
        id: confirmations
        visible: feed.readable && feed.delivery.batch.approvedCount > 0 && feed.offset === 0
            && (!feed.compact || feed.reportIndex === 0)
        Layout.fillWidth: true; Layout.minimumWidth: 0; Layout.leftMargin: 36
        property bool opened: false
        readonly property string runId: feed.delivery.batch.id || ""
        onRunIdChanged: opened = false
        onVisibleChanged: if (!visible) opened = false
        readonly property var events: {
            if (!opened || !visible) return []
            const count = feed.delivery.batch.approvedCount
            const run = feed.delivery.runtime.workflowGraphRunDetails(runId)
            if (!count || run.project !== feed.delivery.projectId || run.id !== runId) return []
            const names = new Map((run.graph?.nodes || []).filter(n=>n.kind===5).map(n=>[n.id,n.name]))
            return (run.history || []).filter(e=>e.state===4 && names.has(e.node))
                .map(e=>names.get(e.node) + "  ·  " + Qt.formatDateTime(new Date(e.at),"yyyy-MM-dd hh:mm:ss"))
        }
        RowLayout {
            Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 12
            Design.InterfaceLabel {
                Layout.minimumWidth: 0
                text: Design.UiText.format("已有 %1 次审批通过",[feed.delivery.batch.approvedCount || 0]); elide: Text.ElideRight
                font.pixelSize: 12; color: Design.Theme.secondary
            }
            Design.DialogAction {
                quiet: true
                text: Design.UiText.get(confirmations.opened ? "收起审批记录" : "查看审批记录")
                onClicked: confirmations.opened = !confirmations.opened
            }
            Item { Layout.fillWidth: true }
        }
        Repeater {
            model: confirmations.events
            delegate: Design.InterfaceLabel {
                required property string modelData
                Layout.fillWidth: true; Layout.minimumWidth: 0
                text: modelData; textFormat: Text.PlainText; wrapMode: Text.Wrap
                font.pixelSize: 13; color: Design.Theme.text
            }
        }
        Design.InterfaceLabel {
            visible: confirmations.opened && !confirmations.events.length
            text: Design.UiText.get("审批记录当前不可用")
            color: Design.Theme.warning; font.pixelSize: 12
        }
    }
    Repeater {
        model: feed.delivery.batch.supplements || []
        delegate: Design.DialogAction {
            required property var modelData
            Layout.maximumWidth: feed.width
            quiet: true
            text: Design.UiText.format("查看补证 · %1 · 批次 #%2 · %3",[
                modelData.sourceTitle.slice(0,24), modelData.id.slice(0,8),
                Design.UiText.get(modelData.approvalCount > 0 ? "待审批" : Graph.runLabel(modelData))])
            onClicked: feed.delivery.flowRequested(modelData.id)
        }
    }
    RowLayout {
        readonly property bool previous: feed.compact && feed.reportIndex > 0
        readonly property bool next: feed.compact && feed.reportIndex + 1 < feed.reports.length
        id: pager
        visible: previous || next || feed.offset > 0 || feed.candidates.length > feed.offset + 5
        Design.DialogAction {
            visible: pager.previous || feed.offset > 0
            text: Design.UiText.get("上一页")
            quiet: true
            onClicked: {
                if (pager.previous) feed.reportIndex--
                else {
                    feed.offset = Math.max(0,feed.offset - 5)
                    if (feed.compact) feed.reportIndex = Math.max(0,feed.reports.length - 1)
                }
            }
        }
        Design.DialogAction {
            visible: pager.next || feed.candidates.length > feed.offset + 5
            text: Design.UiText.get("下一页")
            quiet: true
            onClicked: if (pager.next) feed.reportIndex++; else feed.offset += 5
        }
    }
}
