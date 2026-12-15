pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 任务回报是交付记录的只读投影，不写入用户消息，也不进入下一轮模型上下文。
ColumnLayout {
    id: feed
    required property var delivery
    spacing: 20
    property bool compact: false
    readonly property var candidates: delivery.rows.filter(t => t.report === 1 && t.hasRun === 1)
        .sort((a,b) => String(b.updatedAt || "").localeCompare(String(a.updatedAt || "")))
    readonly property bool readable: visible && delivery.observing &&
        delivery.controller.currentProjectId === delivery.projectId && !!delivery.batch.id
    property var reports: []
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
        Layout.maximumWidth: feed.width * 0.86
        horizontalPadding: 16
        verticalPadding: 12
        Accessible.role: Accessible.Button
        Accessible.name: Design.UiText.get("项目目标") + " · " + original.text
        contentItem: Label {
            id: original
            text: {
                // 目标只展示开头一句，原始范围与限制可点开需求文档核对。
                const goalText = feed.delivery.goal.trim()
                const end = goalText.search(/[。！？\n]|[.!?]\s/)
                const limit = end >= 0 ? Math.min(180,end+1) : 180
                return goalText.slice(0,limit).trim() + (goalText.length > limit ? "…" : "")
            }
            maximumLineCount: 3; wrapMode: Text.Wrap; elide: Text.ElideRight
            textFormat: Text.PlainText; color: Design.Theme.text
            font.pixelSize: 14; lineHeightMode: Text.FixedHeight; lineHeight: 23
        }
        background: Rectangle {
            radius: 12
            color: goal.hovered ? Design.Theme.hover : Design.Theme.sidebar
            border.color: goal.visualFocus ? Design.Theme.accent : "transparent"
        }
        onClicked: feed.delivery.goalRequested()
    }
    Repeater {
        model: !feed.readable ? [] : feed.compact ? feed.reports.slice(feed.reportIndex, feed.reportIndex+1) : feed.reports
        delegate: ColumnLayout {
            id: row
            required property var modelData
            readonly property string role: feed.delivery.role(modelData)
            readonly property string employee: feed.delivery.name(modelData)
            property string quote: ""
            property int files: 0
            property bool allowed: false
            spacing: 6
            Layout.fillWidth: true
            // 只保存授权后的短摘录；切离项目或撤权时不得保留上一位员工的正文。
            function reload() {
                const d = feed.delivery
                const source = feed.readable ? d.runtime.workflowGraphTaskDetails(d.batch.id,modelData.id) : null
                const doc = source?.document
                allowed = !!doc?.digest && doc.id === modelData.id &&
                    source.task?.memberId === modelData.member && source.task?.project === d.projectId
                quote = allowed ? feed.excerpt(doc.source || "") : ""
                files = allowed ? (doc.outputs?.items?.length || 0) : 0
            }
            Component.onCompleted: reload()
            visible: allowed
            ItemDelegate {
                id: author
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: 30; padding: 0
                Accessible.role: Accessible.Button
                Accessible.name: [Design.UiText.get("打开员工会话"), row.employee, row.modelData.title].join(" · ")
                background: Rectangle { radius: 6; color: author.hovered || author.visualFocus ? Design.Theme.hover : "transparent" }
                contentItem: RowLayout {
                    spacing: 9
                    Rectangle {
                        implicitWidth: 24; implicitHeight: 24; radius: 12
                        color: Design.Theme.selected
                        Label { anchors.centerIn: parent; text: row.employee.slice(0,1) || "AI"; font.pixelSize: 12; color: Design.Theme.accent }
                    }
                    Label { text: "AI"; font.pixelSize: 12; color: Design.Theme.accent }
                    Label {
                        text: row.employee; font.pixelSize: 13; font.weight: Font.Medium
                        Layout.maximumWidth: Math.max(48,feed.width*0.28)
                        textFormat: Text.PlainText; elide: Text.ElideRight; color: Design.Theme.text
                    }
                    Label {
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        text: row.role; font.pixelSize: 12; color: Design.Theme.secondary
                        textFormat: Text.PlainText; elide: Text.ElideRight
                    }
                }
                onClicked: feed.delivery.inspect(row.modelData.id,false)
            }
            Label {
                Layout.leftMargin: 34; Layout.fillWidth: true; Layout.minimumWidth: 0
                text: row.quote; visible: !!text; textFormat: Text.PlainText
                font.pixelSize: 13; lineHeightMode: Text.FixedHeight; lineHeight: 22
                color: Design.Theme.text; maximumLineCount: 2; elide: Text.ElideRight; wrapMode: Text.Wrap
            }
            ItemDelegate {
                id: artifact
                Layout.fillWidth: true; Layout.minimumWidth: 0; Layout.leftMargin: 34
                implicitHeight: 42; horizontalPadding: 12; verticalPadding: 4
                visible: row.allowed
                highlighted: feed.delivery.selectedTask === row.modelData.id
                Accessible.role: Accessible.Button
                Accessible.name: Design.UiText.get("查看成果") + " · " + row.modelData.title
                contentItem: RowLayout {
                    spacing: 10
                    Design.Icon { name: "file"; color: artifact.highlighted ? Design.Theme.accent : Design.Theme.secondary }
                    Label {
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        text: feed.delivery.taskLabel(row.modelData); textFormat: Text.PlainText; elide: Text.ElideRight
                        font.pixelSize: 13; color: Design.Theme.text
                    }
                    Label {
                        text: Design.UiText.format("交付文件 %1",[row.files])
                        visible: row.files > 0 && artifact.width > 300
                        font.pixelSize: 12; color: Design.Theme.secondary
                    }
                    Design.Icon { name: "right" }
                }
                background: Rectangle {
                    radius: 8; border.color: artifact.highlighted || artifact.visualFocus ? Design.Theme.accent : Design.Theme.border
                    color: artifact.highlighted ? Design.Theme.selected : artifact.hovered ? Design.Theme.hover : Design.Theme.background
                }
                onClicked: feed.delivery.inspect(row.modelData.id,true)
            }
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
