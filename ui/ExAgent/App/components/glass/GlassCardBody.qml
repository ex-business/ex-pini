pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Shapes
import ExAgent.App as Design
import "ThreadProgress.js" as Progress
import "WorkflowGraph.js" as Graph

// 工作台只消费会话已经确认归属的批次。打开会话、文档和审批均交回原入口校验。
Item {
    id: root
    required property int tileId
    required property var delivery
    required property string projectTitle
    property bool filesReady: false
    property int requirementCount: 0
    // 未选择需求时不把缺少上下文显示为零任务，规划和审批仍使用原入口。
    readonly property bool chooseRequirement: !started && requirementCount > 0 &&
        tileId >= 1 && tileId <= 6 && !(tileId === 6 && showPlan && planning.approval)
    property Design.GlassPlanning planning
    readonly property bool showPlan: !started && !!planning?.known && !!delivery &&
                                     delivery.controller.currentProjectId === delivery.projectId
    signal action(int key, string taskId)

    readonly property bool dark: Design.Theme.dark
    readonly property color ink: dark ? "#f0f5ff" : "#162546"
    readonly property color muted: dark ? "#bac9df" : "#4f607d"
    readonly property color blue: dark ? "#b1caff" : "#254ed7"
    readonly property color accent: dark ? "#88acff" : "#486dff"
    readonly property color mint: dark ? "#84efce" : "#1aa992"
    readonly property color glass: dark ? "#74324872" : "#97ffffff"
    readonly property int inset: width < 320 || height < 190 ? 15 : 21
    readonly property bool wide: width >= 480
    readonly property int body: Design.Theme.bodySize
    readonly property string cardTitle: Design.UiText.get(["项目经理","项目进度","团队协作","任务依赖",
                                                         "成果预览","资源用量","待办审批","快捷操作"][tileId])
    // 工作台隐藏时不重复构建协作栏的任务投影，切换项目后也不沿用上一批次。
    readonly property var batch: visible && delivery && delivery.controller.currentProjectId === delivery.projectId ?
        delivery.batch : ({})
    readonly property int taskComplete: 4  // TeamTaskState::Complete
    readonly property bool started: !!batch.id
    readonly property var tasks: started ? delivery.rows : []
    readonly property int pending: tileId !== 6 ? 0 : started ? delivery.actionCount :
                                   showPlan && planning.approval ? 1 : 0
    // 只在任务类组件实例化投影，沿用协作栏对实际运行、审批等待和验收状态的区分。
    readonly property var entries: tasks.length && tileId >= 1 && tileId <= 3 ?
        Progress.project(delivery, new Map(), Design.Theme, Graph.waitLabel, Design.UiText.get) : []
    readonly property string focusId: delivery?.selectedTask || delivery?.focusTask?.id ||
                                      batch.deliveryTask || tasks[tasks.length - 1]?.id || ""

    component Copy: Text {
        font.family: Design.Theme.font
        font.pixelSize: root.body
        color: root.ink
        textFormat: Text.PlainText
        elide: Text.ElideRight
        maximumLineCount: 1
        verticalAlignment: Text.AlignVCenter
    }
    component Hit: AbstractButton {
        id: hit
        property bool filled: false
        property bool pill: false
        padding: 0
        hoverEnabled: true
        Accessible.name: text
        HoverHandler { enabled: hit.enabled; cursorShape: Qt.PointingHandCursor }
        background: Rectangle {
            radius: hit.pill ? height / 2 : 12
            color: hit.down ? Qt.alpha(root.accent, 0.17) :
                   hit.hovered ? Qt.alpha(root.accent, 0.10) : hit.filled ? root.glass : "transparent"
            border.color: hit.visualFocus ? root.blue : hit.filled ? Qt.alpha("white", root.dark ? 0.14 : 0.66) : "transparent"
        }
    }
    RowLayout {
        x: root.inset
        y: root.inset - 2
        height: Math.max(24,root.body + 6)
        width: Math.max(0, root.width - root.inset - 80)
        spacing: 8
        Shape {
            Layout.preferredWidth: 19; Layout.preferredHeight: 19
            preferredRendererType: Shape.CurveRenderer
            transform: Scale { xScale: 19 / 24; yScale: 19 / 24 }
            ShapePath {
                strokeColor: root.blue; fillColor: "transparent"; strokeWidth: 1.9
                capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                PathSvg {
                    path: [
                        "M10 3Q10 11 2 12Q10 13 10 21Q11 13 18 12Q11 11 10 3ZM19 2v6m-3-3h6",
                        "M11 3a9 9 0 1 0 10 10H11zM15 2v7h7a8 8 0 0 0-7-7",
                        "M15 20v-2a4 4 0 0 0-4-4H7a4 4 0 0 0-4 4v2M13 7a4 4 0 1 1-8 0 4 4 0 1 1 8 0M17 4q6 3 0 7M18 15q4 1 4 5",
                        "M9 3h6v5H9zM3 16h6v5H3zM15 16h6v5h-6zM12 8v4M6 16v-4h12v4",
                        "M3 4h18v16H3zM3 16l6-6 6 6 3-3 3 3M15 8h.25",
                        "M2 12h5l3-8 4 16 3-8h5",
                        "M8 5H4v16h16V5h-4M8 3h8v4H8zM8 14l3 3 5-6",
                        "M14 2L4 14h7l-1 8 10-12h-7z"
                    ][root.tileId]
                }
            }
        }
        Copy {
            Layout.minimumWidth: 0; Layout.maximumWidth: parent.width - (root.pending ? 70 : 28)
            font.pixelSize: Design.Theme.sectionSize; font.weight: Font.DemiBold
            text: root.cardTitle
        }
        Rectangle {
            visible: root.pending > 0
            implicitHeight: root.body + 7; implicitWidth: Math.max(implicitHeight, tally.implicitWidth + 10)
            radius: height / 2; color: Qt.alpha(root.accent, 0.12)
            Copy {
                id: tally
                anchors.centerIn: parent
                color: root.blue; font.weight: Font.DemiBold; font.pixelSize: Design.Theme.captionSize
                text: root.pending > 99 ? "99+" : root.pending
            }
        }
        Item { Layout.fillWidth: true }
    }
    Loader {
        anchors.fill: parent
        anchors.margins: root.inset
        anchors.topMargin: root.inset + Math.max(31, root.body + 12)
        sourceComponent: root.chooseRequirement ? selection : [manager, projectProgress, root.tasks.length ? team : idle,
                          root.tasks.length ? flow : idle, preview, usage, review, quick][root.tileId]
    }
    Component {
        id: selection
        Item {
            Lead {
                title: Design.UiText.get(["", "选择需求查看进度", "按需求查看分工", "按需求查看依赖",
                    "按需求查看成果", "按需求查看用量", "按需求核对审批"][root.tileId])
                detail: root.tileId === 1 ? Design.UiText.format("当前项目有 %1 项需求",[root.requirementCount]) : ""
                link: Design.UiText.get(root.requirementCount === 1 ? "进入需求" : "选择需求")
                targetKey: 13
            }
        }
    }
    component Lead: Column {
        id: lead
        required property string title
        required property string detail
        required property string link
        required property int targetKey
        spacing: parent.height > 140 ? 11 : 6
        width: parent.width
        anchors.verticalCenter: parent.verticalCenter
        Copy {
            width: lead.width
            text: lead.title
            font.pixelSize: root.tileId === 0 && root.wide ? root.body + 7 : root.body + 2
            font.weight: Font.DemiBold
        }
        Copy {
            width: lead.width
            text: lead.detail
            visible: !!text
            color: root.muted
            wrapMode: Text.Wrap
            maximumLineCount: Math.max(1, Math.min(5, Math.floor((lead.parent.height - root.body * 2 - 42) / (root.body + 6))))
        }
        Hit {
            id: go
            height: Math.max(32,root.body + 13)
            width: Math.min(lead.width, contentItem.implicitWidth + (filled ? 26 : 4))
            filled: root.tileId === 0; pill: true
            text: lead.link
            contentItem: RowLayout {
                spacing: 7
                Item { Layout.fillWidth: true }
                Copy {
                    Layout.minimumWidth: 0
                    text: go.text; color: root.blue
                    font.pixelSize: Design.Theme.captionSize; font.weight: Font.DemiBold
                }
                Design.Icon { name: "forward"; color: root.blue }
                Item { Layout.fillWidth: true }
            }
            onClicked: root.action(lead.targetKey, "")
        }
    }
    Component {
        id: manager
        Item {
            Image {
                id: mascot
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: root.wide ? -11 : 0
                width: parent.width * (root.wide ? 0.37 : 0.30)
                height: parent.height + (root.wide ? 36 : 0)
                fillMode: Image.PreserveAspectFit
                source: Qt.resolvedUrl("../assets/glass-bot.svg")
                sourceSize.width: 680; mipmap: true
                Accessible.ignored: true
            }
            Lead {
                width: parent.width - mascot.width - 6
                title: root.started ? root.delivery.phase : root.showPlan ? root.planning.title : Design.UiText.get(root.projectTitle ? "从一句需求开始" : "创建第一个项目")
                detail: root.started ? root.delivery.summary : root.showPlan ? root.planning.detail : Graph.headline(root.delivery?.goal) ||
                    Design.UiText.get(root.delivery ? "在项目会话中说明需求，安排团队协作。" : "创建项目后，和项目经理讨论需求。")
                link: root.showPlan ? root.planning.link : Design.UiText.get(root.delivery ? "查看协作" : "新建项目")
                targetKey: root.delivery ? 0 : 9
            }
        }
    }
    Component {
        id: review
        Item {
            readonly property bool attention: root.started && (!!root.pending || !!root.delivery?.attention)
            readonly property bool sessionApproval: root.showPlan && root.planning.approval
            // 连接不可用时没有可信的待办数量，不能把查不到当成零。
            readonly property bool offline: root.showPlan && root.planning.phase === Design.GlassPlanning.Unavailable
            Lead {
                title: parent.offline ? Design.UiText.get("审批状态待核对") :
                    parent.sessionApproval ? Design.UiText.get("待确认操作权限") :
                    !root.started ? Design.UiText.get("暂无审批请求") :
                    !parent.attention ? Design.UiText.get("暂无待办") : root.delivery.unresolved ?
                    root.delivery.phase : root.delivery.gates[0]?.name || root.delivery.phase
                detail: parent.offline ? Design.UiText.get("恢复连接后，请在原会话中核对。") :
                    parent.sessionApproval ? Design.UiText.get("请检查操作内容及授权范围。") :
                    parent.attention ? root.delivery.summary :
                    Design.UiText.get(root.started ? "需要确认时，相关任务会显示在这里。" : "有新请求时会在这里提醒。")
                link: parent.sessionApproval ? root.planning.link :
                    Design.UiText.get(parent.attention ? "查看待办" : root.delivery ? "查看协作" : "新建项目")
                targetKey: parent.attention ? 6 : root.delivery ? 0 : 9
            }
        }
    }
    Component {
        id: idle
        Item {
            Lead {
                title: Design.UiText.get(root.tileId === 2 ? "还没有分工" : "暂无任务依赖")
                detail: Design.UiText.get(root.tileId === 2 ? "任务派发后显示成员和进度。" : "任务派发后显示前后关系。")
                link: Design.UiText.get(!root.delivery ? "新建项目" : root.tileId === 2 ? "查看团队" : "查看协作")
                targetKey: !root.delivery ? 9 : root.tileId === 2 ? 2 : 0
            }
        }
    }
    Component {
        id: projectProgress
        Hit {
            id: meter
            readonly property int total: root.entries.length
            readonly property int done: root.entries.filter(row => row.state === root.taskComplete).length
            readonly property int running: root.entries.filter(row => row.running).length
            readonly property int rest: total - done - running
            readonly property bool queued: root.entries.every(row => row.state === root.taskComplete || row.running || row.state === Graph.TaskQueued)
            text: root.cardTitle + "  " + (total ? done + "/" + total : Design.UiText.get("暂无任务"))
            onClicked: root.action(root.started ? 1 : root.delivery ? 0 : 9, "")
            contentItem: RowLayout {
                spacing: Math.min(40, meter.width * 0.065)
                Item { Layout.fillWidth: true; visible: root.wide }
                Item {
                    id: ring
                    Layout.preferredWidth: Math.max(1, Math.min(meter.width * 0.40, meter.height - 6, 182))
                    Layout.preferredHeight: Layout.preferredWidth
                    readonly property real size: Math.min(width,height)
                    readonly property real thickness: Math.max(2, size / 11)
                    Rectangle {
                        anchors.centerIn: parent
                        width: ring.size; height: width; radius: width / 2
                        color: "transparent"; border.color: Qt.alpha(root.muted,0.16); border.width: ring.thickness
                    }
                    Shape {
                        anchors.fill: parent
                        visible: meter.done > 0
                        preferredRendererType: Shape.CurveRenderer
                        ShapePath {
                            fillColor: "transparent"; strokeColor: root.accent; strokeWidth: ring.thickness
                            capStyle: ShapePath.RoundCap
                            PathAngleArc {
                                centerX: ring.width / 2; centerY: ring.height / 2
                                radiusX: Math.max(0, (ring.size - ring.thickness) / 2); radiusY: radiusX
                                startAngle: -90; sweepAngle: meter.total ? 360 * meter.done / meter.total : 0
                            }
                        }
                    }
                    Copy {
                        anchors.centerIn: parent
                        font.pixelSize: Math.min(36, Math.max(root.body,ring.size * 0.225)); font.weight: Font.DemiBold
                        text: meter.total ? Math.floor(100 * meter.done / meter.total) + "%" : "—"
                    }
                }
                ColumnLayout {
                    Layout.preferredWidth: Math.min(210, meter.width * 0.44)
                    Layout.minimumWidth: Math.min(110,meter.width * 0.46)
                    spacing: Math.max(4,Math.min(16, meter.height / 3 - root.body - 9))
                    Repeater {
                        model: [meter.done, meter.running, meter.rest]
                        delegate: RowLayout {
                            id: stat
                            required property int index
                            required property int modelData
                            Layout.fillWidth: true
                            spacing: 7
                            Rectangle {
                                implicitWidth: 8; implicitHeight: 8; radius: 4
                                color: [root.accent,root.mint,"#91a6c7"][stat.index]
                            }
                            Copy {
                                Layout.fillWidth: true; Layout.minimumWidth: 0
                                text: Design.UiText.get(["已完成","进行中",meter.queued ? "待开始" : "其他"][stat.index])
                                color: root.muted; font.pixelSize: Design.Theme.captionSize
                            }
                            Copy { text: meter.total ? stat.modelData : "—"; font.weight: Font.DemiBold }
                        }
                    }
                }
                Item { Layout.fillWidth: true; visible: root.wide }
            }
        }
    }
    Component {
        id: team
        Item {
            id: members
            // 同一成员可多次执行。以任务定位，优先保留当前任务附近的协作记录。
            readonly property int limit: Math.max(1,Math.floor(height / Math.max(28,root.body + 13)))
            readonly property var shown: {
                const i = root.entries.findIndex(e => e.id === root.focusId)
                const start = Math.max(0, Math.min(i - 1, root.entries.length - limit))
                return root.entries.slice(start, start + limit)
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                Repeater {
                    model: members.shown
                    delegate: Hit {
                        id: member
                        required property var modelData
                        width: members.width
                        height: Math.min(48, Math.floor(members.height / members.shown.length))
                        text: modelData.caption
                        ToolTip.visible: hovered
                        ToolTip.delay: 500
                        ToolTip.text: text.replace(/&/g,"&amp;").replace(/</g,"&lt;")
                        onClicked: root.action(2,modelData.id)
                        contentItem: RowLayout {
                            spacing: 8
                            Design.DefaultAvatar {
                                Layout.preferredWidth: Math.min(30,member.height - 4)
                                Layout.preferredHeight: Layout.preferredWidth
                                identity: member.modelData.person || member.modelData.task.member || member.modelData.id
                            }
                            Copy {
                                visible: !!text
                                text: member.modelData.person
                                Layout.maximumWidth: member.width * 0.30
                                font.weight: Font.DemiBold
                            }
                            Copy {
                                Layout.fillWidth: true; Layout.minimumWidth: 0
                                color: root.muted; font.pixelSize: Design.Theme.captionSize
                                text: !root.wide && member.modelData.person ?
                                    root.delivery.role(member.modelData.task) || member.modelData.title : member.modelData.title
                            }
                            Rectangle {
                                visible: member.modelData.running
                                implicitWidth: 6; implicitHeight: 6; radius: 3; color: root.accent
                            }
                            Copy {
                                Layout.maximumWidth: member.width * 0.35
                                font.pixelSize: Design.Theme.captionSize
                                text: member.modelData.label
                                color: member.modelData.running ? root.blue : member.modelData.ink
                            }
                        }
                    }
                }
            }
        }
    }
    Component {
        id: flow
        Hit {
            id: diagram
            text: Design.UiText.get("查看依赖图")
            onClicked: root.action(3,"")
            // 只截取焦点附近的三层，不为省略的步骤补画连线。完整拓扑由流程图负责。
            readonly property var layers: Progress.layers(root.entries)
            readonly property int lanes: Math.max(1,Math.min(4, Math.floor(height / (root.body + 26))))
            readonly property var nodes: {
                const center = layers.findIndex(level => level.tasks.some(t => t.id === root.focusId))
                const start = Math.max(0,Math.min(center - 1,layers.length - 3))
                const columns = layers.slice(start,start + 3)
                const points = []
                columns.forEach((level,c) => {
                    const i = level.tasks.findIndex(t => t.id === root.focusId)
                    const first = Math.max(0,Math.min(i - 1,level.tasks.length - lanes))
                    const rows = level.tasks.slice(first,first + lanes)
                    rows.forEach((t,j) => points.push({entry:t, col:c, x:(c + 0.5) / columns.length, y:(j + 0.5) / rows.length}))
                })
                return points
            }
            readonly property real boxWidth: Math.min(190, width * (layers.length < 2 ? 0.86 : layers.length === 2 ? 0.39 : 0.265))
            contentItem: Item {
                Canvas {
                    anchors.fill: parent
                    readonly property var nodes: diagram.nodes
                    readonly property color selected: root.accent
                    readonly property real span: diagram.boxWidth
                    onNodesChanged: requestPaint()
                    onSelectedChanged: requestPaint()
                    onSpanChanged: requestPaint()
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()
                    onPaint: {
                        const ctx = getContext("2d")
                        ctx.clearRect(0,0,width,height)
                        ctx.lineWidth = 1.8
                        for (const a of nodes) {
                            for (const b of nodes) {
                                if (a.col + 1 !== b.col || !b.entry.dependencies?.includes(a.entry.id)) continue
                                ctx.strokeStyle = a.entry.state === root.taskComplete ? selected : "#95a9ce"
                                ctx.setLineDash(a.entry.state === root.taskComplete ? [] : [4,3])
                                const mid = (a.x + b.x) * width / 2
                                ctx.beginPath()
                                ctx.moveTo(a.x * width + span / 2,a.y * height)
                                ctx.bezierCurveTo(mid,a.y * height,mid,b.y * height,b.x * width - span / 2,b.y * height)
                                ctx.stroke()
                            }
                        }
                    }
                }
                Repeater {
                    model: diagram.nodes
                    delegate: Rectangle {
                        id: node
                        required property var modelData
                        readonly property var entry: modelData.entry
                        readonly property color tone: entry.state === root.taskComplete ? root.mint : entry.running ? root.accent : entry.ink
                        width: diagram.boxWidth
                        height: Math.min(diagram.height / diagram.lanes - 6,root.wide ? 62 : root.body + 24)
                        x: Math.round(modelData.x * diagram.width - width / 2)
                        y: Math.round(modelData.y * diagram.height - height / 2)
                        color: Qt.alpha(tone,0.10); border.color: Qt.alpha(tone,0.35); radius: 12
                        Column {
                            anchors.centerIn: parent
                            width: parent.width - 8
                            Copy {
                                width: parent.width; horizontalAlignment: Text.AlignHCenter
                                font.pixelSize: Design.Theme.captionSize; font.weight: Font.Medium
                                text: root.wide ? node.entry.title : node.entry.person || node.entry.title
                            }
                            Copy {
                                visible: node.height >= root.body * 2 + 13
                                width: parent.width; horizontalAlignment: Text.AlignHCenter
                                font.pixelSize: Design.Theme.captionSize; color: root.muted
                                text: [node.entry.person,node.entry.label].filter(Boolean).join(" · ")
                            }
                        }
                    }
                }
            }
        }
    }
    Component {
        id: preview
        Hit {
            id: report
            // 索引仅含已派发任务的标题和归属。禁止根据 report 标志预读正文或附件。
            readonly property var latest: root.tasks.filter(t => t.report === 1 && t.hasRun === 1)
                .reduce((last,t) => !last || String(last.updatedAt) <= String(t.updatedAt) ? t : last, null)
            enabled: !!latest || root.filesReady || !root.delivery
            text: latest ? root.delivery.taskLabel(latest) : Design.UiText.get("暂无交付成果")
            onClicked: root.action(root.delivery ? 4 : 9, latest?.id || "")
            contentItem: ColumnLayout {
                spacing: 8
                Rectangle {
                    id: cover
                    Layout.fillWidth: true; Layout.fillHeight: true
                    radius: 13; clip: true
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0; color: root.dark ? "#365179" : "#c3e7ff" }
                        GradientStop { position: 1; color: root.dark ? "#443f76" : "#ced3ff" }
                    }
                    Rectangle {
                        x: parent.width * 0.24; y: parent.height * 0.2
                        width: parent.width * 0.8; height: width; radius: width / 2
                        color: Qt.alpha("white",0.16)
                    }
                    Rectangle {
                        anchors.centerIn: parent
                        width: Math.min(100, parent.height * 0.68); height: width
                        color: root.glass; radius: width * 0.25; rotation: -9
                        Design.Icon {
                            anchors.centerIn: parent
                            width: parent.width * 0.65; height: width
                            color: root.blue; name: report.latest ? "files" : "folder"
                        }
                    }
                    Rectangle {
                        visible: !!report.latest
                        anchors.right: parent.right; anchors.bottom: parent.bottom; anchors.margins: 9
                        width: 26; height: 26; radius: 9; color: "#5e142d61"
                        Design.Icon { anchors.centerIn: parent; name: "expand"; color: "white" }
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    Copy {
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        text: report.text; font.weight: Font.DemiBold
                    }
                    Copy {
                        Layout.maximumWidth: report.width * 0.35
                        text: report.latest ? root.delivery.name(report.latest) : ""
                        color: root.muted; font.pixelSize: Design.Theme.captionSize
                    }
                }
            }
        }
    }
    Component {
        id: usage
        Hit {
            id: stats
            text: root.cardTitle
            onClicked: root.action(root.started ? 5 : root.delivery ? 0 : 9,"")
            // 缺失费用或计时不记成零。执行时长使用剔除审批等待的员工累计耗时。
            readonly property bool tokensReady: !!root.batch.runs && !root.batch.missing
            readonly property bool timed: !!root.batch.runs && !root.batch.missingTiming && root.batch.knownExecutionMs >= 0
            readonly property var readings: {
                const tokens = root.batch.tokens
                const seconds = Math.round(root.batch.knownExecutionMs / 1000)
                return [!tokensReady ? "—" : tokens >= 1000000 ? (tokens / 1000000).toFixed(1) + "M" :
                        tokens >= 1000 ? (tokens / 1000).toFixed(1) + "K" : String(tokens),
                        !timed ? "—" : seconds >= 3600 ? (seconds / 3600).toFixed(1) + "h" :
                        seconds >= 60 ? Math.floor(seconds / 60) + "m" : seconds + "s",
                        root.batch.active ?? "—"]
            }
            // 只有任务汇总，没有逐分钟采样。用派发记录顺序展示各任务的实际 Token 用量。
            readonly property var samples: tokensReady ? root.tasks.filter(t => t.runs && !t.missing).slice(-64).map(t => t.tokens) : []
            ToolTip.visible: hovered && samples.length > 1
            ToolTip.delay: 500
            ToolTip.text: Design.UiText.format("最近 %1 项任务的 Token 用量",[samples.length])
            contentItem: ColumnLayout {
                spacing: 9
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    Repeater {
                        model: stats.readings
                        delegate: Column {
                            id: measure
                            required property var modelData
                            required property int index
                            Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.minimumWidth: 0
                            spacing: 2
                            Copy {
                                width: parent.width; text: measure.modelData
                                font.pixelSize: root.body + 5; font.weight: Font.DemiBold
                                fontSizeMode: Text.HorizontalFit; minimumPixelSize: root.body
                            }
                            Copy {
                                width: parent.width; color: root.muted; font.pixelSize: Design.Theme.captionSize
                                text: Design.UiText.get(["Token 用量","执行时长","当前并发"][measure.index])
                            }
                        }
                    }
                }
                Item {
                    Layout.fillWidth: true; Layout.fillHeight: true
                    Copy {
                        anchors.fill: parent; visible: stats.samples.length < 2
                        color: root.muted; font.pixelSize: Design.Theme.captionSize
                        text: Design.UiText.get(!root.batch.runs ? "执行后显示用量" :
                                root.batch.missing ? "用量不完整" : "暂无更多用量记录")
                    }
                    Canvas {
                        anchors.fill: parent
                        readonly property var values: stats.samples
                        readonly property color stroke: root.accent
                        onValuesChanged: requestPaint()
                        onStrokeChanged: requestPaint()
                        onWidthChanged: requestPaint()
                        onHeightChanged: requestPaint()
                        onPaint: {
                            const ctx = getContext("2d")
                            ctx.clearRect(0,0,width,height)
                            if (values.length < 2 || height < 10) return
                            const max = Math.max(1,...values)
                            const dx = (width - 8) / (values.length - 1)
                            const y = v => height - 5 - (height - 10) * v / max
                            ctx.beginPath()
                            ctx.moveTo(4,y(values[0]))
                            for (let i = 1; i < values.length; i++) {
                                const mid = 4 + (i - 0.5) * dx
                                ctx.bezierCurveTo(mid,y(values[i-1]),mid,y(values[i]),4 + dx * i,y(values[i]))
                            }
                            ctx.lineWidth = 2.1; ctx.strokeStyle = stroke; ctx.stroke()
                            const shade = ctx.createLinearGradient(0,0,0,height)
                            shade.addColorStop(0,Qt.alpha(stroke,0.30))
                            shade.addColorStop(1,Qt.alpha(stroke,0))
                            ctx.lineTo(width - 4,height); ctx.lineTo(4,height)
                            ctx.fillStyle = shade; ctx.fill()
                            ctx.beginPath()
                            ctx.arc(width - 4,y(values[values.length - 1]),3.5,0,Math.PI*2)
                            ctx.fillStyle = stroke; ctx.fill()
                        }
                    }
                }
            }
        }
    }
    Component {
        id: quick
        GridLayout {
            columns: 2; columnSpacing: 9; rowSpacing: 9
            Repeater {
                model: 4
                delegate: Hit {
                    id: button
                    required property int index
                    Layout.fillWidth: true; Layout.fillHeight: true; Layout.minimumWidth: 0
                    Layout.preferredWidth: 1; Layout.preferredHeight: 1
                    filled: true
                    enabled: index === 2 ? root.filesReady : !!root.delivery || index === 0 || index === 3
                    opacity: enabled ? 1 : 0.55
                    text: Design.UiText.get([root.delivery ? "项目会话" : "新建项目","需求文档","交付文件","插件中心"][index])
                    onClicked: root.action([root.delivery ? 12 : 9,7,11,8][index],"")
                    contentItem: RowLayout {
                        spacing: button.width < 130 ? 4 : 8
                        Item { Layout.fillWidth: true }
                        Design.Icon {
                            name: [root.delivery ? "chat" : "plus","file","folder","connections"][button.index]
                            color: root.blue
                        }
                        Copy { text: button.text; Layout.minimumWidth: 0; font.pixelSize: Design.Theme.captionSize }
                        Item { Layout.fillWidth: true }
                    }
                }
            }
        }
    }
}
