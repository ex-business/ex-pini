pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import "WorkflowGraph.js" as Graph
import ExAgent.App as Design

// 模板来自项目实际发布版本，运行历史读取摘要；本页不隐式创建项目、改写草稿或启动模型。
Control {
    id: root
    property bool notificationsOpen: false
    required property var controller
    signal sessionRequested(string session)
    signal designRequested(string project, int version)
    signal runRequested(string project, string run)
    signal fileRequested(string path)
    signal imageRequested(var image)
    signal approvalRequested()
    readonly property var projects: controller.projects.rows.filter(p => p.kind === ProjectNavigator.ProjectRow && p.project !== "inbox" && !p.sampleGroup && p.organizationKind !== 2)
    Design.ProjectRoutingDialog { id:routing;runtime:root.controller.teamRuntime;projectId:root.projectId }
    property string projectId: ""
    property int section: 2
    readonly property bool hasConversation: section === 2 && !!flowChat.sessionId && flowChat.sessionId === controller.currentSessionId
    property int settingsPage: 0
    property string historySelection: ""
    signal originalTaskOpened(string task)
    signal historyRequestedAgain(string runId)
    function showHistory(id) {
        section=2
        historySelection=id
        if (settingsAvailable) {
            // 消息和影响页复用同一阅读器，重复定位时不依赖组件重新创建。
            const reused = settingsPage === 3 || settingsPage === 4
            settingsPage = 4
            if (reused) historyRequestedAgain(id)
        }
        else if (id) runRequested(projectId,id)
    }
    readonly property bool settingsAvailable: hasConversation && !flowChat.setup && flowChat.inputReady
    onSettingsAvailableChanged: if (!settingsAvailable) settingsPage = 0
    property var graphRecord: ({})
    property var versions: []
    property var runs: []
    property string failure: ""
    padding: 0
    // 全景只读取配置快照；保留下方会话与输入草稿，退出时无需重建。
    signal workspaceRequested()
    signal teamSetupRequested()
    signal newProjectRequested(string draft)
    function receiveProject(project, text) {
        const key = "2:" + project + ":" + project
        ChatImageDrafts.move("start:flow", "start:" + key)
        flowChat.startPane.save(key, text)
        if (flowStart.draft === text) flowStart.save("flow", "")
        begin(project)
    }
    function openOverview() {
        section = 2
        refresh()
        overview.active = !!projectId
    }
    Loader {
        id: overview
        transform: Design.EntranceMotion {
            id: overviewMotion
            targetItem: overview
            ready: overview.status === Loader.Ready
        }
        opacity: overviewMotion.contentOpacity
        active: false
        anchors.fill: parent
        z: 2
        sourceComponent: Design.WorkflowOverview {
            useWindowHeading: true
            record: root.graphRecord
            employees: root.controller.teamRuntime.employeeOverview(root.projectId, "")
            runs: root.runs
            onBackRequested: overview.active = false
            onRunRequested: run => {
                // 总览进入冻结批次时留在流程会话，历史列表仍使用原来的项目定位。
                runView.show(run, selection)
                if (runView.visible) overview.active = false
            }
        }
    }
    Design.ConversationFlowView {
        id: runView
        controller: root.controller
        projectId: root.projectId
        onParticipationRequested: (run, token) => { close(); participation.show(run, token) }
        onSessionRequested: session => { close(); root.sessionRequested(session) }
    }
    Design.GraphParticipationDialog {
        id: participation
        runtime: root.controller.teamRuntime
        onConversationOpened: session => root.sessionRequested(session)
    }
    function begin(target) {
        projectId = projects.some(p => p.project === target) ? target : projects[0]?.project || ""
        section = 2
        overview.active = false
        scheduleRefresh()
    }
    // 切换归属和显示面板可发生在同一事件内，合并刷新且只读取最终选中的项目。
    property bool refreshPending: false
    function scheduleRefresh() {
        if (!visible || refreshPending) return
        refreshPending = true
        Qt.callLater(flushRefresh)
    }
    function flushRefresh() {
        if (refreshPending) refresh()
    }
    function refresh() {
        refreshPending = false
        if (!visible)
            return;
        if (!projectId) {
            graphRecord = ({});
            versions = [];
            runs = [];
            failure = "";
            return;
        }
        const graph = controller.teamRuntime.workflowGraph(projectId);
        if (JSON.stringify(graphRecord) !== JSON.stringify(graph)) {
            graphRecord = graph
            versions = graph.versions || []
        }
        failure = graph.error || "";
        refreshRuns();
    }
    function refreshRuns() {
        if (!visible)
            return;
        const next = projectId ? controller.teamRuntime.workflowGraphRuns(projectId) : [];
        if (JSON.stringify(next) !== JSON.stringify(runs))
            runs = next;
    }
    onProjectIdChanged: {
        participation.close()
        settingsPage = 0
        historySelection = ""
        // 新项目刷新完成前不可使用上一项目的版本、历史或只读视图。
        overview.active = false
        graphRecord = ({})
        runs = []
        versions = []
        failure = ""
        scheduleRefresh()
    }
    onVisibleChanged: {
        if (visible) {
            scheduleRefresh()
            return
        }
        // 菜单挂在窗口浮层，离开流程时须关闭，避免旧项目操作覆盖新会话。
        workflowMenu.close()
        settingsPage = 0
        runView.close()
        participation.close()
    }
    Connections {
        target: root.controller.teamRuntime
        function onChanged() {
            root.scheduleRefresh()
        }
    }
    contentItem: ColumnLayout {
        visible: !overview.active
        spacing: 0
        Design.ConversationHeaderTitle {
            Layout.fillWidth: true
            subtitle: Design.UiText.get("流程")
            breadcrumb: root.projects.length ? projectPath : null
            Component {
                id: projectPath
                Item {
                    Design.DialogSelect {
                        id: switcher
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(parent.width, Math.max(100, pathMetrics.advanceWidth + 28))
                        TextMetrics { id: pathMetrics; font: switcher.font; text: switcher.displayText }
                        height: 24
                        leftPadding: 0
                        rightPadding: 24
                        model: root.projects
                        textRole: "title"
                        currentIndex: root.projects.findIndex(p => p.project === root.projectId)
                        Accessible.name: Design.UiText.get("流程所属项目")
                        onActivated: i => root.projectId = root.projects[i].project
                        popupWidth: Math.max(width, Math.min(320, root.width - 32))
                        displayText: Design.UiText.get("流程") + " / " + currentText
                        captionColor: hovered || popup.visible ? Design.Theme.accent : Design.Theme.secondary
                        font.pixelSize: Design.Theme.captionSize
                        background: Rectangle {
                            color: "transparent"
                            border.color: switcher.visualFocus ? Design.Theme.accent : "transparent"
                            radius: 4
                        }
                    }
                }
            }
            title: root.section === 2 ? root.graphRecord.graph?.name || Design.UiText.get("流程设计会话")
                : Design.UiText.get(root.section === 0 ? "已发布模板" : "运行历史")
            actions: [
                Design.DialogAction {visible:!!root.projectId && root.width>=800 && root.section!==2; text:Design.UiText.get("项目绑定");onClicked:routing.begin(0)},
                Design.DialogAction {
                    visible: !!root.projectId && root.section === 2 && root.width >= 600
                    enabled: !!root.projectId
                    text: Design.UiText.get("查看流程图")
                    onClicked: root.openOverview()
                },
                Design.IconButton { id: moreButton; iconName: "dots"; tooltip: Design.UiText.get("流程操作"); onClicked: workflowMenu.popup(moreButton, 0, moreButton.height) },
                Design.IconButton {
                    visible: !!root.projectId && root.section === 2 && !root.notificationsOpen; iconName: "sidebar"; iconSize: 20
                    tooltip: Design.UiText.get("流程上下文"); checkable: true
                    checked: conversationLayout.contextVisible; onClicked: conversationLayout.toggle()
                },
                Design.DialogAction {
                    visible: !!root.projectId && root.section !== 2
                    text: Design.UiText.get("新建或编辑流程")
                    primary: true
                    enabled: !!root.projectId
                    onClicked: root.designRequested(root.projectId, 0)
                }
            ]
        }
        RowLayout {
            visible:root.section!==2
            Layout.fillWidth: true
            Layout.leftMargin:24;Layout.rightMargin:24
            spacing: 24
            Design.WorkbenchTab {
                text: Design.UiText.get("流程设计会话")
                checked: root.section === 2
                onClicked: root.section = 2
            }
            Design.WorkbenchTab {
                text: Design.UiText.get("已发布模板")
                checked: root.section === 0
                onClicked: root.section = 0
            }
            Design.WorkbenchTab {
                text: Design.UiText.get("运行历史")
                checked: root.section === 1
                onClicked: root.section = 1
            }
            Item {
                Layout.fillWidth: true
            }
        }
        Design.InterfaceLabel {
            visible: !!root.failure
            Layout.fillWidth: true
            text: root.failure
            wrapMode: Text.Wrap
            color: Design.Theme.danger
        }
        Design.ConversationStart {
            id: flowStart
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Layout.maximumWidth: Design.ChatPreferences.textWidth
            Layout.alignment: Qt.AlignHCenter
            visible: !root.projectId
            scope: "flow"
            title: Design.UiText.get("希望 AI 怎样协作？")
            hint: Design.UiText.get("描述你希望怎样协作…")
            writable: root.controller.projects.writable
            action: Design.UiText.get("新建项目")
            onRequested: root.newProjectRequested(draft)
        }
        Design.WorkbenchEmptyState {
            visible: !!root.projectId && (root.section < 2 && (root.section === 0 ? !root.versions.length : !root.runs.length))
            Layout.fillWidth: true
            heading: Design.UiText.get(root.section === 0 ? "暂无已发布流程" : "暂无运行记录")
            description: Design.UiText.get(root.section === 0 ? "在流程设计器中配置员工、节点和连接，校验后发布固定版本。" : "启动已发布流程后，可在这里查看节点进度与历史产出。")
        }
        Design.ConversationSplitView {
            id:conversationLayout
            contextEnabled: !root.notificationsOpen
            expanded: true
            visible:root.section===2 && !!root.projectId
            Layout.fillWidth:true;Layout.fillHeight:true
            Design.ConfigurationConversationPane {
                id: flowChat
                onSessionIdChanged: root.settingsPage = 0
                onDetailSubmitted: root.settingsPage = 0
                conversationDetail: !root.settingsAvailable || !root.settingsPage ? null
                                    : root.settingsPage === 5 ? deliveryStatus
                                    : root.settingsPage >= 3 ? decisions : settings
                Component {
                    id: deliveryStatus
                    ScrollView {
                        id: statusScroll
                        contentWidth:availableWidth;clip:true
                        ColumnLayout {
                            width:Math.max(0, statusScroll.availableWidth-8);spacing:16
                            RowLayout {
                                Layout.fillWidth:true
                                Design.InterfaceLabel {Layout.fillWidth:true;text:Design.UiText.get("来源与投递");font.pixelSize:Design.Theme.pageTitleSize;font.weight:Font.Medium;color:Design.Theme.text}
                                Design.DialogAction {quiet:true;text:Design.UiText.get("返回会话");onClicked:root.settingsPage=0}
                            }
                            Design.WorkflowTriggerSummary {
                                Layout.fillWidth:true;controller:root.controller
                                onConfigurationPrepared: root.settingsPage = 0
                            }
                        }
                    }
                }
                Component {
                    id: decisions
                    Design.WorkflowDecisionHistory {
                        id: historyReader
                        Connections {
                            target: root
                            function onHistoryRequestedAgain(runId) {
                                historyReader.selectRun(runId)
                            }
                        }
                        runtime: root.controller.teamRuntime
                        messages: root.settingsPage===4
                        initialRun: messages ? root.historySelection : ""
                        runs: root.runs
                        onSessionRequested:(session,task)=>{
                            root.controller.selectSession(session)
                            if(root.controller.currentSessionId===session)root.originalTaskOpened(task)
                        }
                        project: root.projectId
                        onClosed: root.settingsPage = 0
                        onRunRequested: run => root.runRequested(root.projectId, run)
                    }
                }
                Component {
                    id: settings
                    Design.WorkflowSettings {
                        controller: root.controller; session: flowChat.sessionId; project: root.projectId
                        page: root.settingsPage
                        onPageRequested: page => root.settingsPage = page
                        onSaved: root.refresh()
                    }
                }
                teamSetupAvailable: true
                onTeamRequested: root.teamSetupRequested()
                anchors.fill:parent;anchors.margins:24
                controller:root.controller;kind:2;ownerId:root.projectId;projectId:root.projectId
                onFileRequested:path=>root.fileRequested(path)
                onImageRequested:image=>root.imageRequested(image)
                onApprovalRequested:root.approvalRequested()
            }
            contextContent: Design.WorkflowConversationContext {
                latestRun: root.runs.find(run => run.project === root.projectId) || null
                onHistoryRequested: runId => {
                    if (conversationLayout.compact) conversationLayout.closeContext()
                    root.showHistory(runId)
                }
                projectId:root.projectId;onRoutingRequested:routing.begin(0)
                // 窄窗操作完成后露出会话或明细，宽屏保留用户原先的并排布局。
                onDeliveryRequested: {
                    if (!root.settingsAvailable) return
                    root.settingsPage = 5
                    if (conversationLayout.compact) conversationLayout.closeContext()
                }
                onConfigurationPrepared: {
                    root.settingsPage = 0
                    if (conversationLayout.compact) conversationLayout.closeContext()
                }
                anchors.fill:parent
                controller:root.controller;record:root.graphRecord;designEnabled:!!root.projectId
                // 触发器属于实际任职，不把其他会话的配置追加到本机助手。
                triggerEnabled: root.hasConversation && !flowChat.setup && flowChat.inputReady
                onDesignRequested:root.openOverview()
                onCloseRequested:conversationLayout.closeContext()
            }
        }
        ScrollView {
            id: list
            Layout.margins:24
            visible: root.section < 2 && (root.section === 0 ? root.versions.length > 0 : root.runs.length > 0)
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: availableWidth
            clip: true
            ColumnLayout {
                width: list.availableWidth
                spacing: 12
                Repeater {
                    // 设计会话仍读取运行摘要，仅在打开列表时创建历史卡片。
                    model: root.section === 0 ? root.versions : root.section === 1 ? root.runs : []
                    delegate: Design.ProjectEntryCard {
                        id: entry
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: 72
                        title: root.section === 0 ? (modelData.graph.name || root.projects.find(p => p.project === root.projectId)?.title || Design.UiText.get("项目流程")) + " · v" + modelData.revision : String(modelData.goal || "").split(/\r?\n/,1)[0]
                        detail: root.section === 0 ? Design.UiText.format("%1 个节点 · 发布于 %2", [(modelData.graph.nodes || []).length, Qt.formatDateTime(new Date(modelData.createdAt), "yyyy-MM-dd hh:mm")]) : [Design.UiText.format("流程 v%1",[modelData.version]),Graph.runDetail(modelData,Design.UiText.get)].filter(Boolean).join(" · ") + " · " + Qt.formatDateTime(new Date(modelData.updatedAt), "yyyy-MM-dd hh:mm")
                        iconName: root.section === 0 ? "branch" : "history"
                        badge: root.section === 0 ? Design.UiText.get("查看设计") : Design.UiText.get(Graph.runLabel(modelData))
                        badgeColor: root.section === 0 ? Design.Theme.secondary : Graph.outcomeColor(modelData,Design.Theme)
                        onClicked: root.section === 0 ? root.designRequested(root.projectId, modelData.revision) : root.showHistory(modelData.id)
                    }
                }
            }
        }
        Item {
            visible: !!root.projectId && root.section < 2 && (root.section === 0 ? !root.versions.length : !root.runs.length)
            Layout.fillHeight: true
        }
    }
    Design.ContextMenu {
        id:workflowMenu
        Design.ContextMenuItem {visible:root.hasConversation;text:Design.UiText.get("查看工作区");onTriggered:root.workspaceRequested()}
        Design.ContextMenuItem {visible:root.settingsAvailable;text:Design.UiText.get("运行消息");onTriggered:root.showHistory("")}
        Design.ContextMenuItem {visible:root.settingsAvailable;text:Design.UiText.get("来源与投递");onTriggered:root.settingsPage=5}
        Design.ContextMenuItem {visible:root.settingsAvailable;text:Design.UiText.get("执行影响");onTriggered:root.settingsPage=3}
        Design.ContextMenuItem {visible:root.settingsAvailable;text:Design.UiText.get("配置总览");onTriggered:root.settingsPage=1}
        Design.ContextMenuItem {visible:root.settingsAvailable;text:Design.UiText.get("输出与回复");onTriggered:root.settingsPage=2}
        Design.ContextMenuItem {visible:(root.width<800 || root.section===2) && !!root.projectId;text:Design.UiText.get("项目绑定");onTriggered:routing.begin(0)}
        Design.ContextMenuItem {text:Design.UiText.get("刷新流程");onTriggered:root.refresh()}
        Design.ContextMenuItem {visible:!!root.projectId && root.section===2 && root.width<600;text:Design.UiText.get("展开流程图");enabled:!!root.projectId;onTriggered:root.openOverview()}
        Design.ContextMenuItem {text:Design.UiText.get("流程设计会话");onTriggered:root.section=2}
        Design.ContextMenuItem {text:Design.UiText.get("已发布模板");onTriggered:root.section=0}
        Design.ContextMenuItem {text:Design.UiText.get("运行历史");onTriggered:root.section=1}
        MenuSeparator {}
        Design.ContextMenuItem {text:Design.UiText.get("打开流程设计器");enabled:!!root.projectId;onTriggered:root.designRequested(root.projectId,0)}
    }

}
