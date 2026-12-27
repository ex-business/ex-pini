pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "WorkflowGraph.js" as Graph

Control {
    id: root
    visible: false
    z: 20
    padding: 24
    topPadding: 0
    bottomPadding: 0
    font.family: Design.Theme.font
    font.pixelSize: Design.Theme.bodySize
    property string title: Design.UiText.get("流程设计器")
    signal closed
    function open() {
        visible = true;
        opacity = 0;
        entrance.restart();
        forceActiveFocus();
    }
    function close() {
        entrance.stop();
        visible = false;
        opacity = 1;
        closed();
    }
    NumberAnimation {
        id: entrance
        target: root
        property: "opacity"
        from: 0
        to: 1
        duration: Design.Theme.pressDuration
        easing.type: Easing.OutCubic
    }
    Keys.onEscapePressed: event => {
        if (root.connecting)
            root.connecting = "";
        else
            root.requestLeave();
        event.accepted = true;
    }
    property bool workspaceMode: false
    property real workspaceTop: 120
    readonly property int nodeWidth: 224
    readonly property int nodeHeight: 76
    property real viewScale: 1
    // 缩放只影响画布展示；节点坐标、发布快照和拖动写回仍使用原始画布单位。
    function zoomTo(scale) {
        const next = Math.max(0.1, Math.min(1.5, scale));
        const centerX = (viewport.contentX + viewport.width / 2) / viewScale;
        const centerY = (viewport.contentY + viewport.height / 2) / viewScale;
        viewScale = next;
        viewport.contentX = Math.max(0, Math.min(viewport.contentWidth - viewport.width, centerX * next - viewport.width / 2));
        viewport.contentY = Math.max(0, Math.min(viewport.contentHeight - viewport.height, centerY * next - viewport.height / 2));
    }
    function fitCanvas() {
        if (!graph.nodes.length) { zoomTo(1); return; }
        const left = Math.min(...graph.nodes.map(n => n.x));
        const top = Math.min(...graph.nodes.map(n => n.y));
        const right = Math.max(...graph.nodes.map(n => n.x + nodeWidth));
        const bottom = Math.max(...graph.nodes.map(n => n.y + nodeHeight));
        zoomTo(Math.min(1, (viewport.width - 48) / (right - left), (viewport.height - 48) / (bottom - top)));
        viewport.contentX = Math.max(0, Math.min(viewport.contentWidth - viewport.width, (left + right) * viewScale / 2 - viewport.width / 2));
        viewport.contentY = Math.max(0, Math.min(viewport.contentHeight - viewport.height, (top + bottom) * viewScale / 2 - viewport.height / 2));
    }
    property string projectId: ""
    property string draftProjectLabel: ""
    property var employees: []
    property var graph: Graph.initial()
    property var versions: []
    property string selected: ""
    property string connecting: ""
    property string draggingNode: ""
    property point dragPosition: Qt.point(0, 0)
    function displayedNode(node) {
        return node.id === draggingNode ? {
            x: dragPosition.x,
            y: dragPosition.y
        } : node;
    }
    property var errors: []
    property var undoStack: []
    property var redoStack: []
    readonly property var node: graph.nodes.find(n => n.id === selected) || ({})
    // 嵌入项目工作区时不遮罩整窗，导航与项目页签保持可见。
    x: workspaceMode ? 0 : Math.max(0, (parent.width - width) / 2)
    y: workspaceMode ? workspaceTop : Math.max(0, (parent.height - height) / 2)
    width: workspaceMode ? parent.width : Math.min(960, parent.width - 40)
    height: workspaceMode ? Math.max(360, parent.height - workspaceTop) : Math.min(720, parent.height - 40)
    background: Rectangle {
        color: Design.Theme.background
        radius: root.workspaceMode ? 0 : Design.Theme.dialogRadius
        border.color: root.workspaceMode ? "transparent" : Design.Theme.border
    }

    required property var controller
    property int viewMode: 0
    required property var runtime
    property int revision: 0
    readonly property int publishedState: 1
    property string savedGraph: ""
    property int draftSource: 0
    property int savedSource: 0
    property var retainedDraft: null
    function snapshot() { return {graph: Graph.copy(graph), source: draftSource} }
    function compare(source, target) {
        const lines = []
        for (const n of target.nodes) {
            const old = source.nodes.find(a => a.id === n.id)
            if (!old) lines.push("新增  " + n.name)
            else if (JSON.stringify(old) !== JSON.stringify(n)) {
                const fields = []
                if (old.name !== n.name) fields.push(old.name+" → "+n.name)
                if ((old.staffMode || 0) !== (n.staffMode || 0) || JSON.stringify(old.standbys || []) !== JSON.stringify(n.standbys || []))
                    fields.push("同岗调度变化")
                if (old.employee !== n.employee) fields.push("负责人变化")
                if ((old.effort || 0) !== (n.effort || 0)) fields.push("推理强度变化")
                if (old.prompt !== n.prompt) fields.push("任务说明变化")
                lines.push("修改  " + n.name + "  ·  " + (fields.join("、") || "节点属性变化"))
            }
        }
        for (const n of source.nodes)
            if (!target.nodes.some(a => a.id === n.id)) lines.push("移除  " + n.name)
        if (JSON.stringify(source.edges) !== JSON.stringify(target.edges)) lines.push("连线或分支条件变化")
        return lines.join("\n") || "节点及连线一致"
    }
    property bool loadFailed: false
    property var pendingLeaveAction: null
    property var pendingEdits: []
    readonly property bool dirty: draftSource !== savedSource || JSON.stringify(workingGraph()) !== savedGraph
    // 输入先归属具体节点/连接，未失焦也参与脏状态；发布前统一提交，避免切页丢字。
    function workingGraph() {
        if (!pendingEdits.length)
            return graph;
        const next = Graph.copy(graph);
        for (const edit of pendingEdits) {
            const target = edit.kind === 1 ? next.nodes.find(n => n.id === edit.id) : next.edges.find(e => e.from === edit.from && e.to === edit.to);
            if (target)
                target[edit.field] = edit.value;
        }
        return next;
    }
    function queueEdit(edit) {
        pendingEdits = pendingEdits.filter(e => !(e.kind === edit.kind && e.id === edit.id && e.from === edit.from && e.to === edit.to && e.field === edit.field)).concat([edit]);
    }
    function flushForm() {
        if (!pendingEdits.length)
            return;
        const next = workingGraph();
        pendingEdits = [];
        if (JSON.stringify(next) !== JSON.stringify(graph))
            edit(next);
    }
    function begin(project, members) {
        if (projectId && dirty) {
            requestLeave(function () {
                root.begin(project, members);
            });
            return;
        }
        pendingLeaveAction = null;
        viewScale = 1;
        viewport.contentX = 0;
        viewport.contentY = 0;
        draggingNode = "";
        pendingEdits = [];
        projectId = project;
        draftProjectLabel = controller.projects.rows.find(p => p.project === project && !p.workspace && !p.session)?.title || project;
        employees = members || [];
        draftSource = savedSource = 0;
        retainedDraft = null;
        graph = Graph.initial();
        versions = [];
        revision = 0;
        selected = "";
        connecting = "";
        undoStack = [];
        redoStack = [];
        loadFailed = false;
        savedGraph = JSON.stringify(graph);
        const saved = runtime.workflowGraph(project);
        if (saved.error) {
            loadFailed = true;
            errors = [saved.error];
            open();
            return;
        }
        revision = saved.revision || 0;
        graph = saved.graph || Graph.initial();
        versions = saved.versions || [];
        const origin = versions.slice().reverse().find(v => JSON.stringify(v.graph) === JSON.stringify(graph));
        draftSource = savedSource = saved.draftSource ?? origin?.revision ?? 0;
        savedGraph = JSON.stringify(graph);
        selected = "";
        connecting = "";
        errors = [];
        undoStack = [];
        redoStack = [];
        open();
    }
    function inspectTask(task) {
        runView.inspectTask(task);
    }
    function inspectRun(id) {
        viewMode = 1;
        runView.inspect(id);
    }
    function loadPublished(version) {
        const source = versions.find(v => v.revision === version);
        if (!source) return;
        flushForm();
        skills.begin(Design.WorkflowSkillReview.LoadDraft, {version:version},
            compare(graph, source.graph) + (dirty ? "\n当前未保存内容可通过恢复草稿取回。" : ""));
    }
    function requestLeave(action) {
        pendingLeaveAction = action || null;
        if (dirty)
            leaveReview.open();
        else
            finishLeave();
    }
    function finishLeave() {
        close();
    }
    // 先关闭工作区再执行导航，避免离开回调重入脏状态确认。
    onClosed: {
        const action = pendingLeaveAction;
        pendingLeaveAction = null;
        if (action)
            Qt.callLater(action);
    }
    function edit(next) {
        undoStack = undoStack.concat([snapshot()]).slice(-50);
        redoStack = [];
        graph = next;
        errors = [];
        wires.requestPaint();
    }
    function history(backwards) {
        flushForm();
        const source = backwards ? undoStack : redoStack;
        if (!source.length)
            return;
        const current = snapshot(), entry = source[source.length - 1], next = entry.graph;
        draftSource = entry.source;
        if (backwards) {
            undoStack = source.slice(0, -1);
            redoStack = redoStack.concat([current]);
        } else {
            redoStack = source.slice(0, -1);
            undoStack = undoStack.concat([current]);
        }
        graph = next;
        if (!graph.nodes.some(n => n.id === selected))
            selected = "";
        wires.requestPaint();
    }
    function patch(values) {
        flushForm();
        let next = Graph.copy(graph);
        const target = next.nodes.find(n => n.id === selected);
        if (!target)
            return;
        if (!(values.staffMode === 1 && target.standbys) && Object.keys(values).every(key => target[key] === values[key]))
            return;
        // 更换负责人时清除原候选，防止跨岗位沿用授权。
        if ("employee" in values || "staffMode" in values) {
            delete target.standbys;
            delete target.staffMode;
        }
        Object.assign(target, values);
        edit(next);
    }
    function save(review) {
        flushForm();
        if (loadFailed)
            return false;
        if (!runtime.saveWorkflowGraph(projectId, {
            graph: graph,
            versions: versions,
            draftSource: review ? versions.length : draftSource,
            skillReview: review || {}
        }, revision)) {
            errors = [runtime.error];
            return false;
        }
        revision += 1;
        if (review) {
            versions = runtime.workflowGraph(projectId).versions;
            draftSource = versions.length;
        }
        savedSource = draftSource;
        savedGraph = JSON.stringify(graph);
        return true;
    }

    function add(kind) {
        flushForm();
        if (loadFailed)
            return;
        if (graph.nodes.length >= 128) {
            errors = [Design.UiText.get("流程最多128个节点")];
            return;
        }
        let n = Graph.copy(graph);
        let id = "node-" + Date.now() + "-" + Math.random().toString(36).slice(2, 10);
        n.nodes.push({
            id: id,
            name: ["", "数字员工", "条件分支", "并行", "循环", "人工审批", "结束"][kind],
            kind: kind,
            x: 80 + (n.nodes.length % 3) * 240,
            y: 80 + Math.floor(n.nodes.length / 3) * 120,
            employee: "",
            limit: 3
        });
        edit(n);
        selected = id;
    }
    function connect(id) {
        flushForm();
        if (!connecting) {
            connecting = id;
            return;
        }
        if (connecting !== id && !graph.edges.some(e => e.from === connecting && e.to === id)) {
            let n = Graph.copy(graph);
            n.edges.push({
                from: connecting,
                to: id,
                label: (() => {
                        const kind = graph.nodes.find(n => n.id === connecting)?.kind;
                        const count = graph.edges.filter(e => e.from === connecting).length;
                        return kind === 2 ? (count === 0 ? "default" : JSON.stringify({
                                field: "score",
                                op: 3,
                                value: 80
                            })) : kind === 4 ? (count === 0 ? "body" : "done") : "";
                    })()
            });
            edit(n);
        }
        connecting = "";
    }

    // 使用真实工作区而非弹窗承载画布，失焦与临时置前都不应关闭编辑内容。
    contentItem: ColumnLayout {
        spacing: 0
        Item {
            implicitHeight: root.workspaceMode ? 0 : 62
            visible: !root.workspaceMode
            Label {
                anchors.fill: parent
                text: root.title
                font.pixelSize: Design.Theme.pageTitleSize
                color: Design.Theme.text
                leftPadding: 24
                topPadding: 24
                bottomPadding: 16
            }
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: 24
            visible: root.viewMode !== 1
            Design.WorkbenchTab {
                text: Design.UiText.get("设计")
                checked: root.viewMode === 0
                onClicked: root.viewMode = 0
            }
            Design.WorkbenchTab {
                text: Design.UiText.get("运行")
                checked: root.viewMode === 1
                onClicked: {
                    root.flushForm();
                    root.viewMode = 1;
                }
            }
            Label {
                visible: root.viewMode === 0
                color: Design.Theme.secondary
                text: "草稿来源 " + (root.draftSource ? "V"+root.draftSource : "未记录") + "    最新发布 " + (root.versions.length ? "V"+root.versions.length : "无")
            }
            Design.DialogAction {
                visible: !!root.retainedDraft && root.viewMode === 0
                text: "恢复未保存草稿"
                onClicked: {
                    root.flushForm()
                    const previous = root.retainedDraft
                    root.retainedDraft = root.snapshot()
                    root.edit(previous.graph)
                    root.draftSource = previous.source
                }
            }
            Item {
                Layout.fillWidth: true
            }
        }
        Design.WorkflowGraphRunPane {
            id: runView
            onEditRequested: root.viewMode = 0
            onExecutionRequested: session => root.requestLeave(function () {
                    root.controller.selectSession(session);
                })
            employees: root.employees
            visible: root.viewMode === 1
            Layout.fillWidth: true
            Layout.fillHeight: true
            controller: root.controller
            runtime: root.runtime
            projectId: root.projectId
            versions: root.versions
        }
        ColumnLayout {
            visible: root.viewMode === 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 12
            RowLayout {
                Layout.fillWidth: true
                Design.DialogSelect {
                    id: kind
                    model: ["数字员工", "条件分支", "并行", "循环", "人工审批", "结束"].map(s => Design.UiText.get(s))
                }
                Design.DialogAction {
                    text: Design.UiText.get("添加节点")
                    onClicked: root.add(kind.currentIndex + 1)
                }
                Design.DialogAction {
                    text: Design.UiText.get("撤销")
                    enabled: root.undoStack.length > 0
                    onClicked: root.history(true)
                }
                Design.DialogAction {
                    text: Design.UiText.get("重做")
                    enabled: root.redoStack.length > 0
                    onClicked: root.history(false)
                }
                Item {
                    Layout.fillWidth: true
                }
                Design.DialogAction {
                    text: Design.UiText.get("校验")
                    onClicked: {
                        root.flushForm();
                        root.errors = root.runtime.validateWorkflowGraph(root.graph);
                    }
                }
                Design.DialogAction {
                    text: Design.UiText.get("保存草稿")
                    enabled: !root.loadFailed && root.runtime.writable
                    onClicked: root.save()
                }
            }
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 16
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumWidth: 240
                    spacing: 0
                Flickable {
                    id: viewport
                    Layout.fillWidth: true
                    Layout.minimumWidth: 240
                    Layout.fillHeight: true
                    clip: true
                    contentWidth: 1800 * root.viewScale
                    contentHeight: 1400 * root.viewScale
                    boundsBehavior: Flickable.StopAtBounds
                    Item {
                        id: graphCanvas
                        width: 1800
                        height: 1400
                        scale: root.viewScale
                        transformOrigin: Item.TopLeft
                    Rectangle {
                        width: 1800
                        height: 1400
                        color: Design.Theme.sidebar
                    }
                    Canvas {
                        id: wires
                        property color wireColor: Design.Theme.secondary
                        onWireColorChanged: requestPaint()
                        onVisibleChanged: if (visible)
                            requestPaint()
                        Connections {
                            target: root
                            function onGraphChanged() {
                                wires.requestPaint();
                            }
                        }
                        width: 1800
                        height: 1400
                        onPaint: {
                            const ctx = getContext("2d");
                            ctx.clearRect(0, 0, width, height);
                            ctx.strokeStyle = wireColor;
                            ctx.lineWidth = 1.5;
                            for (const e of root.graph.edges) {
                                const source = root.graph.nodes.find(n => n.id === e.from), target = root.graph.nodes.find(n => n.id === e.to);
                                if (!source || !target)
                                    continue;
                                const a = root.displayedNode(source), b = root.displayedNode(target);
                                if (!a || !b)
                                    continue;
                                ctx.beginPath();
                                ctx.moveTo(a.x + root.nodeWidth / 2, a.y + root.nodeHeight);
                                ctx.lineTo(a.x + root.nodeWidth / 2, (a.y + root.nodeHeight + b.y) / 2);
                                ctx.lineTo(b.x + root.nodeWidth / 2, (a.y + root.nodeHeight + b.y) / 2);
                                ctx.lineTo(b.x + root.nodeWidth / 2, b.y);
                                ctx.stroke();
                                // 方向箭头与连接共用主题描边，明确表示流程流向。
                                const center = b.x + root.nodeWidth / 2;
                                ctx.beginPath();
                                ctx.moveTo(center - 4, b.y - 6);
                                ctx.lineTo(center, b.y);
                                ctx.lineTo(center + 4, b.y - 6);
                                ctx.stroke();
                            }
                        }
                    }
                    Repeater {
                        model: root.graph.nodes
                        delegate: Rectangle {
                            id: tile
                            required property var modelData
                            Accessible.role: Accessible.Button
                            Accessible.name: modelData.name
                            Accessible.onPressAction: root.selected = modelData.id
                            x: modelData.x
                            y: modelData.y
                            onXChanged: if (root.draggingNode === modelData.id) {
                                root.dragPosition = Qt.point(x, y);
                                wires.requestPaint();
                            }
                            onYChanged: if (root.draggingNode === modelData.id) {
                                root.dragPosition = Qt.point(x, y);
                                wires.requestPaint();
                            }
                            width: root.nodeWidth
                            height: root.nodeHeight
                            radius: Design.Theme.controlRadius
                            color: root.selected === modelData.id ? Design.Theme.selected : Design.Theme.background
                            border.color: root.selected === modelData.id ? Design.Theme.accent : Design.Theme.border
                            Column {
                                anchors.fill: parent
                                anchors.margins: 16
                                anchors.topMargin: 12
                                spacing: 8
                                Row {
                                    spacing: 8
                                    Design.Icon {
                                        width: 20
                                        height: 20
                                        name: ["", "employee", "condition", "parallel", "loop", "approval", "check"][tile.modelData.kind] || "employee"
                                    }
                                    Label {
                                        width: root.nodeWidth - 68
                                        text: tile.modelData.name
                                        elide: Text.ElideRight
                                        color: Design.Theme.text
                                        font.pixelSize: Design.Theme.bodySize
                                        font.weight: Font.Medium
                                        lineHeightMode: Text.FixedHeight
                                        lineHeight: Design.Theme.bodyLineHeight
                                    }
                                }
                                Label {
                                    text: tile.modelData.kind === 1 ? root.employees.find(e => e.id === tile.modelData.employee)?.name || Design.UiText.get("未配置员工") : Design.UiText.get(({
                                            2: "按结果选择分支",
                                            3: "全部分支完成后汇合",
                                            4: "有限次数循环",
                                            5: "由你审批",
                                            6: "流程结束"
                                        })[tile.modelData.kind] || "流程控制")
                                    color: Design.Theme.secondary
                                    font.pixelSize: Design.Theme.captionSize
                                }
                            }
                            // 拖动只预览位置；释放时按稳定节点ID提交，不能依赖 modelData 对象可写回模型。
                            property var moveOrigin: null
                            MouseArea {
                                anchors.fill: parent
                                preventStealing: true
                                property point pressOffset: Qt.point(0, 0)
                                onPositionChanged: mouse => {
                                    if (!pressed || !tile.moveOrigin)
                                        return;
                                    // 使用画布坐标计算位移，避免移动目标自身改变局部坐标后产生回跳。
                                    const point = mapToItem(graphCanvas, mouse.x, mouse.y);
                                    tile.x = Math.max(0, Math.min(1800 - root.nodeWidth, point.x - pressOffset.x));
                                    tile.y = Math.max(0, Math.min(1400 - root.nodeHeight, point.y - pressOffset.y));
                                }
                                onPressed: mouse => {
                                    pressOffset = Qt.point(mouse.x, mouse.y);
                                    const id = tile.modelData.id;
                                    root.flushForm();
                                    root.selected = id;
                                    tile.moveOrigin = Graph.copy(root.graph);
                                    root.dragPosition = Qt.point(tile.x, tile.y);
                                    root.draggingNode = id;
                                }
                                onReleased: {
                                    if (!tile.moveOrigin)
                                        return;
                                    const next = Graph.copy(root.graph);
                                    const target = next.nodes.find(n => n.id === tile.modelData.id);
                                    if (target) {
                                        target.x = Math.max(0, Math.min(1800 - root.nodeWidth, Math.round(tile.x / 8) * 8));
                                        target.y = Math.max(0, Math.min(1400 - root.nodeHeight, Math.round(tile.y / 8) * 8));
                                    }
                                    tile.moveOrigin = null;
                                    root.draggingNode = "";
                                    restoreBindings();
                                    if (JSON.stringify(next) !== JSON.stringify(root.graph))
                                        root.edit(next);
                                    wires.requestPaint();
                                }
                                onCanceled: {
                                    tile.moveOrigin = null;
                                    root.draggingNode = "";
                                    restoreBindings();
                                    wires.requestPaint();
                                }
                                function restoreBindings() {
                                    // 拖动预览解除的位置绑定，在完成或取消后显式恢复。
                                    tile.x = Qt.binding(function () {
                                        return tile.modelData.x;
                                    });
                                    tile.y = Qt.binding(function () {
                                        return tile.modelData.y;
                                    });
                                }
                            }
                            // 端口提供独立焦点与名称，鼠标和辅助操作共用同一连线入口。
                            AbstractButton {
                                width: 32
                                height: 32
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: -16
                                Accessible.name: tile.modelData.name + " · " + Design.UiText.get("连接端口")
                                onClicked: root.connect(tile.modelData.id)
                                background: Rectangle {
                                    anchors.centerIn: parent
                                    width: 8
                                    height: 8
                                    radius: 4
                                    color: root.connecting === tile.modelData.id ? Design.Theme.accent : Design.Theme.background
                                    border.color: Design.Theme.accent
                                    border.width: parent.activeFocus ? 2 : 1
                                }
                            }
                        }
                    }
                    }
                    ScrollBar.vertical: ScrollBar {}
                    ScrollBar.horizontal: ScrollBar {}
                }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        Design.IconButton { iconName: "minus"; tooltip: Design.UiText.get("缩小"); enabled: root.viewScale > 0.1; onClicked: root.zoomTo(root.viewScale - 0.1) }
                        Design.DialogAction { quiet: true; text: Math.round(root.viewScale * 100) + "%"; Accessible.name: Design.UiText.get("重置缩放"); onClicked: root.zoomTo(1) }
                        Design.IconButton { iconName: "plus"; tooltip: Design.UiText.get("放大"); enabled: root.viewScale < 1.5; onClicked: root.zoomTo(root.viewScale + 0.1) }
                        Design.DialogAction { quiet: true; text: Design.UiText.get("适合画布"); onClicked: root.fitCanvas() }
                        Item { Layout.fillWidth: true }
                    }
                }
                // 属性随连接数量增长时在本区滚动，保持画布和弹框尺寸稳定。
                ScrollView {
                    id: propertiesView
                    Layout.preferredWidth: 260
                    Layout.minimumWidth: 220
                    Layout.maximumWidth: 260
                    Layout.fillHeight: true
                    clip: true
                    contentWidth: availableWidth
                    ColumnLayout {
                        width: propertiesView.availableWidth
                        spacing: 12
                        Label {
                            text: Design.UiText.get("节点属性")
                            font.pixelSize: Design.Theme.pageTitleSize
                            color: Design.Theme.text
                        }
                        Label {
                            text: Design.UiText.get(root.connecting ? "选择另一个节点端口完成连线" : "拖动节点；点击两个端口连线")
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            color: Design.Theme.secondary
                        }
                        Design.DialogInput {
                            Layout.fillWidth: true
                            text: root.node.name || ""
                            placeholderText: Design.UiText.get("节点名称")
                            enabled: !!root.selected
                            maximumLength: 120
                            onTextEdited: if (root.selected)
                                root.queueEdit({
                                    kind: 1,
                                    id: root.selected,
                                    field: "name",
                                    value: text
                                })
                            onEditingFinished: root.flushForm()
                        }
                        Label {
                            visible: root.node.kind === 5
                            text: Design.UiText.get("审批用途")
                            color: Design.Theme.secondary
                        }
                        Design.DialogSelect {
                            visible: root.node.kind === 5
                            Layout.fillWidth: true
                            Accessible.name: Design.UiText.get("审批用途")
                            model: [Design.UiText.get("普通审批"), Design.UiText.get("整体验收"), Design.UiText.get("按证据自动验收")]
                            currentIndex: root.node.purpose || 0
                            onActivated: i => root.patch({purpose: i})
                        }
                        Label {
                            visible: root.node.kind === 5
                            Layout.fillWidth: true
                            font.pixelSize: Design.Theme.captionSize
                            wrapMode: Text.Wrap
                            color: Design.Theme.secondary
                            text: Design.UiText.get(root.node.purpose === 2 ? "仅用于低风险终点。核对只读证据与固定版本后自动验收，越权或复核耗尽则拒绝。" : root.node.purpose === 1
                                ? "前接只读验证，后接结束。核对固定交付版本并补齐缺项后，由你确认。"
                                : "普通审批只放行流程，不代表已验收。")
                        }
                        Design.DialogSelect {
                            Layout.fillWidth: true
                            model: root.employees
                            textRole: "name"
                            valueRole: "id"
                            currentIndex: root.employees.findIndex(e => e.id === root.node.employee)
                            visible: root.node.kind === 1
                            enabled: !!root.selected
                            onActivated: i => root.patch({
                                    employee: root.employees[i].id
                                })
                        }
                        Design.DialogSelect {
                            Layout.fillWidth: true
                            visible: root.node.kind === 1
                            enabled: !!root.selected
                            Accessible.name: "节点推理强度"
                            model: ["推理强度 · 自动", "推理强度 · 低", "推理强度 · 中", "推理强度 · 高"]
                            currentIndex: root.node.effort || 0
                            onActivated: i => root.patch({effort: i})
                        }
                        Design.DialogSelect {
                            Layout.fillWidth: true
                            visible: root.node.kind === 1
                            enabled: !!root.node.employee
                            Accessible.name: "首次派发同岗调度"
                            readonly property var others: root.employees.filter(e => e.id !== root.node.employee)
                            readonly property var selectedIds: root.node.standbys || []
                            readonly property int match: selectedIds.length === 1 ? others.findIndex(e => e.id === selectedIds[0]) : -1
                            model: ["固定负责人", "仅分享模板时按同岗匹配"].concat(others.map(e => "候选 · " + e.name),
                                selectedIds.length && match < 0 ? ["已指定候选 · " + selectedIds.length + " 人"] : [])
                            // Qt 更换候选模型时会把当前索引重置为首项，模型完成后再按冻结员工标识定位。
                            function syncSelection() { currentIndex = selectedIndex }
                            onModelChanged: Qt.callLater(syncSelection)
                            onSelectedIndexChanged: Qt.callLater(syncSelection)
                            readonly property int selectedIndex: !root.node.staffMode ? 0 : !selectedIds.length ? 1 : match < 0 ? others.length + 2 : match + 2
                            onActivated: i => {
                                if (i < 2) root.patch({staffMode: i})
                                else if (others[i - 2]) root.patch({staffMode: 1, standbys: [others[i - 2].id]})
                            }
                        }
                        Label {
                            visible: root.node.kind === 1
                            text: Design.UiText.get("任务说明")
                            color: Design.Theme.secondary
                        }
                        TextArea {
                            visible: root.node.kind === 1
                            Layout.fillWidth: true
                            Layout.preferredHeight: 100
                            text: root.node.prompt || ""
                            placeholderText: Design.UiText.get("此节点的输入、工作目标和预期产出")
                            wrapMode: TextEdit.Wrap
                            selectByMouse: true
                            color: Design.Theme.text
                            font.pixelSize: Design.Theme.bodySize
                            background: Rectangle {
                                color: Design.Theme.surface
                                radius: Design.Theme.controlRadius
                                border.color: parent.activeFocus ? Design.Theme.accent : Design.Theme.border
                            }
                            onTextChanged: if (activeFocus && root.selected)
                                root.queueEdit({
                                    kind: 1,
                                    id: root.selected,
                                    field: "prompt",
                                    value: text
                                })
                            onActiveFocusChanged: if (!activeFocus)
                                root.flushForm()
                        }
                        Label {
                            visible: root.node.kind === 3
                            text: Design.UiText.get("汇合节点")
                            color: Design.Theme.secondary
                        }
                        Design.DialogSelect {
                            visible: root.node.kind === 3
                            Layout.fillWidth: true
                            readonly property var targets: root.graph.nodes.filter(n => n.id !== root.selected)
                            model: targets
                            textRole: "name"
                            currentIndex: targets.findIndex(n => n.id === root.node.join)
                            onActivated: i => root.patch({
                                    join: targets[i].id
                                })
                        }
                        Label {
                            visible: root.node.kind === 4
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            text: Design.UiText.get("循环次数：完成后走 done，循环体返回此节点。")
                            color: Design.Theme.secondary
                        }
                        Design.DialogInput {
                            visible: root.node.kind === 4
                            Layout.fillWidth: true
                            text: String(root.node.limit || 3)
                            validator: IntValidator {
                                bottom: 1
                                top: 100
                            }
                            maximumLength: 3
                            onTextEdited: root.queueEdit({
                                kind: 1,
                                id: root.selected,
                                field: "limit",
                                value: Number(text)
                            })
                            onEditingFinished: root.flushForm()
                        }
                        Label {
                            visible: !!root.selected
                            text: Design.UiText.get("输出连接")
                            color: Design.Theme.secondary
                        }
                        Repeater {
                            model: root.graph.edges.filter(e => e.from === root.selected)
                            delegate: Design.WorkflowConnectionEditor {
                                id: edgeRow
                                required property var modelData
                                Layout.fillWidth: true
                                kind: root.node.kind || 1
                                label: modelData.label
                                targetName: root.graph.nodes.find(n => n.id === modelData.to)?.name || ""
                                onEdited: value => root.queueEdit({
                                        kind: 2,
                                        from: modelData.from,
                                        to: modelData.to,
                                        field: "label",
                                        value: value
                                    })
                                onFinished: root.flushForm()
                                onRemoved: {
                                    const from = modelData.from, to = modelData.to;
                                    root.flushForm();
                                    let next = Graph.copy(root.graph);
                                    next.edges = next.edges.filter(e => !(e.from === from && e.to === to));
                                    root.edit(next);
                                }
                            }
                        }

                        Design.DialogAction {
                            text: Design.UiText.get("删除节点")
                            enabled: !!root.selected
                            onClicked: {
                                root.flushForm();
                                let n = Graph.copy(root.graph);
                                n.nodes = n.nodes.filter(n => n.id !== root.selected);
                                n.edges = n.edges.filter(e => e.from !== root.selected && e.to !== root.selected);
                                root.edit(n);
                                root.selected = "";
                            }
                        }
                        Label {
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            text: root.errors.join("\n")
                            color: Design.Theme.danger
                        }
                        Design.DialogSelect {
                            id: releasedVersion
                            Layout.fillWidth: true
                            visible: root.versions.length > 0
                            model: root.versions.map(v => "v" + v.revision + " · " + v.createdAt.slice(0, 10))
                            Accessible.name: Design.UiText.get("已发布版本")
                        }
                        Design.DialogAction {
                            visible: root.versions.length > 0
                            text: Design.UiText.get("载入版本为草稿")
                            onClicked: {
                                const version = root.versions[releasedVersion.currentIndex];
                                if (version) {
                                    root.loadPublished(version.revision);
                                }
                            }
                        }
                        Item {
                            Layout.fillHeight: true
                        }
                        Label {
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            text: Design.UiText.get("发布保存固定快照；在运行模式填写目标后启动，员工权限在派发时重新校验。")
                            color: Design.Theme.secondary
                        }
                        Design.DialogAction {
                            text: Design.UiText.get("发布版本")
                            enabled: !root.loadFailed && !!root.projectId && root.runtime.writable && root.versions.length < 30 && root.errors.length === 0
                            onClicked: {
                                root.flushForm();
                                root.errors = root.runtime.validateWorkflowGraph(root.graph);
                                if (!root.errors.length) {
                                    const origin = root.versions.find(v => v.revision === root.draftSource)
                                    skills.begin(Design.WorkflowSkillReview.Publish,
                                        {graph:root.graph,sourceVersion:root.draftSource},
                                        origin ? root.compare(origin.graph,root.graph) : "未记录来源。候选技能需逐项确认。")
                                }
                            }
                        }
                    }
                }
            }
        }
        Design.WorkbenchDialogActions {
            visible: root.viewMode !== 1 || (runView.showConsole && (!root.workspaceMode || root.dirty))
            Layout.fillWidth: true
            leftPadding: 0
            rightPadding: 0
            primaryText: Design.UiText.get("完成")
            primaryEnabled: !root.loadFailed
            onPrimaryRequested: {
                root.pendingLeaveAction = null;
                if (root.save())
                    root.finishLeave();
            }
            onCancelled: root.requestLeave()
        }
    }
    Design.WorkflowSkillReview {
        id: skills
        runtime: root.runtime
        projectId: root.projectId
        onConfirmed: review => {
            if (loading) {
                const version = root.versions.find(v => v.revision === input.version)
                if (!version) return
                if (root.dirty && !root.retainedDraft) root.retainedDraft = root.snapshot()
                root.edit(Graph.copy(version.graph))
                root.draftSource = version.revision
            } else {
                root.versions = root.versions.concat([{revision:root.versions.length+1,
                    state:root.publishedState,graph:Graph.copy(root.graph),createdAt:new Date().toISOString()}])
                if (!root.save(review)) {
                    root.versions = root.versions.slice(0,-1)
                    issue = root.runtime.error
                    return
                }
            }
            close()
        }
    }
    Design.WorkbenchConfirmDialog {
        id: leaveReview
        closePolicy: Popup.CloseOnEscape
        // 取消只保留编辑，不得在后续“完成”时执行已撤销的导航。
        onRejected: root.pendingLeaveAction = null
        title: Design.UiText.get("保存流程草稿")
        message: Design.UiText.get("流程有未保存修改，保存成功后关闭。")
        contextText: root.draftProjectLabel
        primaryText: Design.UiText.get("保存并关闭")
        secondaryText: Design.UiText.get("放弃本次修改并关闭")
        onSecondaryRequested: {
            // 明确放弃后清除脏状态；隐藏工作区仍可守卫退出，不能反复弹出已放弃的修改。
            root.pendingEdits = [];
            if (root.savedGraph)
                root.graph = JSON.parse(root.savedGraph);
            close();
            root.finishLeave();
        }
        onPrimaryRequested: {
            if (root.save()) {
                close();
                root.finishLeave();
            }
        }
    }
}
