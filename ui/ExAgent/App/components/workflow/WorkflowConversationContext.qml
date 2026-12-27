pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "WorkflowGraph.js" as Graph

Pane {
    id:root
    required property var controller
    required property var record
    required property string projectId
    required property var latestRun
    signal historyRequested(string runId)
    signal routingRequested()
    signal deliveryRequested()
    signal configurationPrepared()
    property bool triggerEnabled: false
    property bool designEnabled: true
    signal designRequested()
    signal closeRequested()
    padding:16
    background:Rectangle {color:Design.Theme.sidebar}
    contentItem:ColumnLayout {
        spacing:16
        Design.ConversationContextHeading {Layout.fillWidth:true;title:Design.UiText.get("流程上下文");onCloseRequested:root.closeRequested()}
        ScrollView {
            id: contextScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: availableWidth
            clip: true
            ColumnLayout {
                width: contextScroll.availableWidth
                spacing: 8
                Design.ConversationRelatedItem {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    highlighted: true
                    enabled: root.designEnabled
                    text: root.record.graph?.name || Design.UiText.get("项目流程")
                    caption: Design.UiText.get("已发布版本") + " · " + (root.record.versions?.length || 0)
                    onClicked: root.designRequested()
                }
                // 项目运行不一定属于正在阅读的会话，只显示真实批次，并按其标识打开历史。
                Design.ConversationRelatedItem {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: Design.UiText.get("最近运行")
                    caption: root.latestRun ? [Design.UiText.format("流程 v%1", [root.latestRun.version]),
                               Design.UiText.get(Graph.runLabel(root.latestRun)),
                               String(root.latestRun.goal || "").split(/\r?\n/,1)[0]].filter(Boolean).join(" · ")
                               : Design.UiText.get("暂无运行记录")
                    enabled: !!root.latestRun
                    onClicked: root.historyRequested(root.latestRun.id)
                }
                Rectangle {
                    Layout.fillWidth: true
                    Layout.topMargin: 16
                    Layout.bottomMargin: 16
                    implicitHeight: 1
                    color: Design.Theme.divider
                }
                Design.InterfaceLabel {
                    visible: !root.triggerEnabled
                    Layout.fillWidth: true
                    text: Design.UiText.get("配置触发器请先选择已授权的数字员工。")
                    wrapMode: Text.Wrap
                    font.pixelSize: Design.Theme.captionSize
                    color: Design.Theme.secondary
                }
                Design.WorkflowTriggerSummary {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    controller: root.controller
                    visible: root.triggerEnabled
                    enabled: visible
                    summaryOnly: true
                    onDetailsRequested: root.deliveryRequested()
                    onConfigurationPrepared: root.configurationPrepared()
                }
                Design.ProjectContextSummary {
                    Layout.fillWidth: true
                    Layout.topMargin: 12
                    runtime: root.controller.teamRuntime
                    projectId: root.projectId
                    onEditRequested: root.routingRequested()
                }
                Design.InterfaceLabel {
                    Layout.fillWidth: true
                    text: Design.UiText.get("运行固定版本；配置变更不扩大权限，不影响原回合。")
                    color: Design.Theme.secondary
                    font.pixelSize: Design.Theme.captionSize
                    wrapMode: Text.Wrap
                }
            }
        }
    }
}
