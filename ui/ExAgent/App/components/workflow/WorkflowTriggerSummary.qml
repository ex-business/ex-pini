pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id:root
    required property var controller
    readonly property var router:controller.teamRuntime?.triggers
    property var record:({})
    property bool summaryOnly: false
    signal detailsRequested()
    signal configurationPrepared()
    // 同一条引导重复点击只回到草稿，保留用户已有文字及其他触发器的讨论。
    function discuss(trigger) {
        if (!controller.currentSessionId || refreshing) return
        const line = Design.UiText.get("请调整触发配置") + " " + trigger.id + "（" + trigger.name + "）。"
        const draft = controller.draft || ""
        if (!draft.split("\n").includes(line))
            controller.draft = draft + (draft ? "\n" : "") + line
        configurationPrepared()
    }
    spacing:12
    property bool refreshing: false
    property bool showAll: false
    // 按会话中的内部事件标识保留展开项，避免新回执重建委托时收起正在阅读的详情。
    property var expandedEvents: []
    function toggleReceipt(id) {
        expandedEvents = expandedEvents.includes(id) ? expandedEvents.filter(key => key !== id)
                                                     : expandedEvents.concat([id])
    }
    function refresh(){
        // overview 会同步重载团队并通知变更，本次读取已经包含最新授权，避免递归查询。
        if(refreshing) return
        refreshing=true
        const session=controller.currentSessionId
        try {
            const next=router?router.overview(session):({})
            if(session===controller.currentSessionId && JSON.stringify(record)!==JSON.stringify(next))
                record=next
        } finally {
            refreshing=false
        }
    }
    Component.onCompleted:refresh()
    Connections {target:root.router;function onChanged(){update.restart()}}
    // 会话或任职变化先撤下旧投影，不能等待下一次来源事件才收回可见内容。
    Connections {target:root.controller;function onSessionChanged(){root.expandedEvents=[];root.showAll=false;root.record=({});update.restart()}}
    Connections {target:root.controller.teamRuntime;function onChanged(){root.refresh()}}
    Timer {id:update;interval:180;onTriggered:root.refresh()}
    Design.InterfaceLabel {
        visible:(root.record.triggers || []).some(t=>t.listener?.state>=3) || (root.record.events || []).some(e=>e.delivery?.state===6)
        Layout.fillWidth:true;wrapMode:Text.Wrap;color:Design.Theme.warning;font.pixelSize:Design.Theme.bodySize
        text:Design.UiText.get("已接收事件保留，来源不支持历史补拉。连接失败最多重试 3 次，其他任务继续。")
    }
    component LinkAction: Design.DialogAction {
        quiet: true
        palette.windowText: Design.Theme.accent
        leftPadding: 6
        rightPadding: 6
    }
    RowLayout {
        Layout.fillWidth: true
        Design.InterfaceLabel {
            Layout.fillWidth: true
            text: Design.UiText.get(root.summaryOnly ? "触发与交付" : "触发与路由")
            font.pixelSize: Design.Theme.bodySize
            font.weight: Font.Medium
            color: Design.Theme.text
        }
        LinkAction {
            visible: !root.summaryOnly && (root.record.triggers || []).some((t,i) => i >= 2 && !(t.listener?.state >= 3))
            text: Design.UiText.get(root.showAll ? "收起" : "全部") + " · " + (root.record.triggers || []).length
            onClicked: root.showAll = !root.showAll
        }
    }
    Design.InterfaceLabel {visible:!(root.record.triggers || []).length;Layout.fillWidth:true;text:Design.UiText.get("在流程会话中描述启动方式，确认配置草稿后再启用。");wrapMode:Text.Wrap;font.pixelSize:Design.Theme.captionSize;color:Design.Theme.secondary}
    Repeater {
        // 折叠时仍显示连接失败和离线中的所有来源，避免异常藏在更多配置内。
        model: (root.record.triggers || []).filter((t,i) => (!root.summaryOnly && (root.showAll || i < 2)) || t.listener?.state >= 3)
        delegate:ColumnLayout {
            id:trigger
            required property var modelData
            Layout.fillWidth:true;spacing:4
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Design.InterfaceLabel {
                    Layout.maximumWidth: Math.max(0, trigger.width - stateLabel.implicitWidth - (discussAction.visible ? discussAction.implicitWidth : 0) - 20)
                    text: trigger.modelData.name
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    font.pixelSize: Design.Theme.bodySize
                    font.weight: Font.Medium
                    color: Design.Theme.text
                }
                Design.InterfaceLabel {
                    id: stateLabel
                    text: Design.UiText.get(["草稿","已启用","已暂停"][trigger.modelData.state]) + " · v" + trigger.modelData.revision
                    font.pixelSize: Design.Theme.captionSize
                    color: trigger.modelData.state === 1 ? Design.Theme.accent : Design.Theme.secondary
                }
                Item { Layout.fillWidth: true }
                LinkAction {
                    id: discussAction
                    visible: trigger.width >= 400
                    text: Design.UiText.get("讨论配置")
                    onClicked: root.discuss(trigger.modelData)
                }
            }
            Design.InterfaceLabel {
                visible:trigger.modelData.kind===2;Layout.fillWidth:true
                text:Design.UiText.get(["本机来源未监听","本机来源正在监听","正在准备来源连接","来源连接失败","来源离线 · 正在重试"][trigger.modelData.listener?.state || 0])
                wrapMode:Text.Wrap;font.pixelSize:Design.Theme.captionSize;color:trigger.modelData.listener?.state===3?Design.Theme.warning:Design.Theme.secondary
            }
            Design.InterfaceLabel {
                visible:trigger.modelData.kind===2 && !!trigger.modelData.listener?.detail;Layout.fillWidth:true
                text:Design.UiText.error(trigger.modelData.listener?.detail || "");textFormat:Text.PlainText;wrapMode:Text.Wrap;font.pixelSize:Design.Theme.captionSize;color:Design.Theme.warning
            }
            LinkAction {
                visible: !discussAction.visible
                text: discussAction.text
                onClicked: root.discuss(trigger.modelData)
            }
            Rectangle { Layout.fillWidth: true; Layout.topMargin: 8; implicitHeight: 1; color: Design.Theme.divider }
        }
    }
    Design.InterfaceLabel {
        visible: root.summaryOnly && !!root.record.triggers?.length
        Layout.fillWidth: true
        color: Design.Theme.secondary
        font.pixelSize: Design.Theme.captionSize
        wrapMode: Text.Wrap
        text: Design.UiText.get("全部") + " " + (root.record.triggers || []).length
              + "   ·   " + Design.UiText.get("已启用") + " " + (root.record.triggers || []).filter(t => t.state === 1).length
    }
    // 右栏只汇总待处理情况。完整来源记录与接管操作在同一会话按需打开。
    Design.DialogAction {
        visible: root.summaryOnly && ((root.record.events || []).length > 0 || (root.record.triggers || []).length > 0)
        Layout.maximumWidth: root.width
        text: Design.UiText.get("来源与投递") + " · " + (root.record.events || []).length
        quiet: false
        onClicked: root.detailsRequested()
    }
    Design.InterfaceLabel {visible:!root.summaryOnly && (root.record.events || []).length>0;Layout.fillWidth:true;Layout.topMargin:12;text:Design.UiText.get("最近来源事件");font.pixelSize:Design.Theme.bodySize;font.weight:Font.Medium;color:Design.Theme.text}
    Repeater {
        model:root.summaryOnly ? (root.record.events || []).filter(e => e.state === 4 || e.state === 6 || e.takeover === 1 || e.delivery?.state === 6)
                               : (root.record.events || [])
        delegate:ColumnLayout {
            id:event
            required property var modelData
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 6
            readonly property bool expanded: !root.summaryOnly && root.expandedEvents.includes(modelData.id)
            readonly property string receipt: modelData.delivery?.detail || ""
            // 只折叠宿主生成的路径和回执编号，错误说明保留在首屏。
            readonly property string outcome: {
                const brief = receipt.replace(/^已生成文档 · [^\n]+\n/, "")
                return (brief || receipt).replace(/(HTTP \d+) · [a-f0-9-]{36}$/i, "$1")
            }
            // 执行结束后，投递仍可能失败或等待重试，不能只显示任务已完成。
            readonly property int deliveryState: modelData.delivery?.state || 0
            readonly property bool deliveryWarning: deliveryState === 5 || deliveryState === 6
            // 有详情时把接管入口放入展开区，正在接管的事件始终能直接恢复。
            readonly property bool hasDetails: !root.summaryOnly && (receipt !== outcome || !!modelData.result)
            GridLayout {
                id: eventRow
                Layout.fillWidth: true
                columns: event.width >= 580 && !event.expanded ? 2 : 1
                columnSpacing: 12
                rowSpacing: 6
                ColumnLayout {
                    id: eventCopy
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: eventRow.columns === 2 ? Math.max(0, event.width - 222) : 0
                    spacing: 5
                    RowLayout {
                        Layout.fillWidth: true
                        Design.InterfaceLabel {Layout.maximumWidth: Math.max(0, eventCopy.width - eventStatus.implicitWidth - 12);text:event.modelData.externalId;textFormat:Text.PlainText;elide:Text.ElideMiddle;Layout.minimumWidth:0;font.pixelSize:Design.Theme.bodySize;font.weight:Font.Medium;color:Design.Theme.text}
                        Design.InterfaceLabel {
                            id: eventStatus
                            text: Design.UiText.get(event.modelData.state === 3 && event.deliveryWarning
                                ? (event.deliveryState === 5 ? "投递失败" : "等待重试")
                                : ["排队中","派发中","执行中","已完成","待核对","已结束","待定位","观察中"][event.modelData.state])
                            font.pixelSize: Design.Theme.captionSize
                            color: event.deliveryWarning || event.modelData.state === 4 || event.modelData.state === 6
                                   ? Design.Theme.warning : Design.Theme.secondary
                        }
                        Item {Layout.fillWidth:true}
                    }
                    Design.InterfaceLabel {visible:!!event.modelData.delivery;Layout.fillWidth:true;text:event.expanded || root.summaryOnly ? event.receipt : event.outcome;textFormat:Text.PlainText;wrapMode:Text.Wrap;font.pixelSize:Design.Theme.captionSize;color:event.deliveryWarning?Design.Theme.warning:Design.Theme.secondary}
                    Design.InterfaceLabel {visible:event.modelData.takeover===1;Layout.fillWidth:true;text:Design.UiText.get("人工接管中，新消息暂不自动派发。");wrapMode:Text.Wrap;font.pixelSize:Design.Theme.captionSize;color:Design.Theme.accent}
                    Design.InterfaceLabel {visible:event.expanded && !root.summaryOnly && !!event.modelData.result;Layout.fillWidth:true;text:visible ? event.modelData.result : "";textFormat:Text.PlainText;wrapMode:Text.Wrap;font.pixelSize:Design.Theme.captionSize;color:Design.Theme.secondary}
                }
                Flow {
                    // 按可见操作的实际宽度右对齐；窄窗换行后仍按键盘顺序阅读。
                    readonly property real naturalWidth: children.reduce((w, button) =>
                        w + (button.visible ? button.implicitWidth + spacing : 0), 0)
                    Layout.fillWidth: eventRow.columns === 1
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: eventRow.columns === 2 ? Math.min(210, naturalWidth) : 0
                    Layout.preferredHeight: implicitHeight
                    Layout.alignment: Qt.AlignTop | Qt.AlignRight
                    spacing: 4
                    LinkAction {visible:event.modelData.state===6;quiet:true;text:Design.UiText.get("定位消息");onClicked:eventAction.show(event.modelData,1)}
                    LinkAction {visible:event.modelData.state===4;quiet:true;text:Design.UiText.get("核对结果");onClicked:eventAction.show(event.modelData,2)}
                    LinkAction {visible:!!event.modelData.route;quiet:true;text:Design.UiText.get("查看会话");onClicked:{const result=root.router.openRoute(root.controller.currentSessionId,event.modelData.route);failure.text=result.error||""}}
                    LinkAction {visible:!!event.modelData.route && (event.expanded || !event.hasDetails || event.modelData.takeover===1);text:Design.UiText.get(event.modelData.takeover===1?"恢复自动处理":"人工接管");onClicked:eventAction.show(event.modelData,event.modelData.takeover===1?4:3)}
                    LinkAction {
                        visible: event.hasDetails
                        quiet: true
                        text: Design.UiText.get(event.expanded ? "收起投递详情" : "投递详情")
                        onClicked: root.toggleReceipt(event.modelData.id)
                    }
                }
            }
            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.divider }
        }
    }
    Design.TriggerEventActionDialog {id:eventAction;router:root.router;onActionCompleted:root.refresh()}
    Design.InterfaceLabel {id:failure;Layout.fillWidth:true;visible:!!text;wrapMode:Text.Wrap;font.pixelSize:Design.Theme.captionSize;color:Design.Theme.warning}
}
