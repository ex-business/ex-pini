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
    signal configureRequested(string text)
    spacing:12
    property bool refreshing: false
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
    Connections {target:root.controller;function onSessionChanged(){root.record=({});update.restart()}}
    Connections {target:root.controller.teamRuntime;function onChanged(){root.refresh()}}
    Timer {id:update;interval:180;onTriggered:root.refresh()}
    Label {
        visible:(root.record.triggers || []).some(t=>t.listener?.state>=3) || (root.record.events || []).some(e=>e.delivery?.state===6)
        Layout.fillWidth:true;wrapMode:Text.Wrap;color:Design.Theme.warning;font.pixelSize:13
        text:Design.UiText.get("已接收事件保留，来源不支持历史补拉。连接失败最多重试 3 次，其他任务继续。")
    }
    Label {Layout.fillWidth:true;text:Design.UiText.get("触发与路由");font.pixelSize:13;font.weight:Font.Medium;color:Design.Theme.text}
    Label {visible:!(root.record.triggers || []).length;Layout.fillWidth:true;text:Design.UiText.get("在流程会话中描述启动方式，确认配置草稿后再启用。");wrapMode:Text.Wrap;font.pixelSize:12;color:Design.Theme.secondary}
    Repeater {
        model:root.record.triggers || []
        delegate:ColumnLayout {
            id:trigger
            required property var modelData
            Layout.fillWidth:true;spacing:4
            Label {Layout.fillWidth:true;text:trigger.modelData.name;textFormat:Text.PlainText;wrapMode:Text.Wrap;font.pixelSize:13;color:Design.Theme.text}
            Label {Layout.fillWidth:true;text:Design.UiText.get(["草稿","已启用","已暂停"][trigger.modelData.state])+" · v"+trigger.modelData.revision;wrapMode:Text.Wrap;font.pixelSize:12;color:trigger.modelData.state===1?Design.Theme.accent:Design.Theme.secondary}
            Label {
                visible:trigger.modelData.kind===2;Layout.fillWidth:true
                text:Design.UiText.get(["本机来源未监听","本机来源正在监听","正在准备来源连接","来源连接失败","来源离线 · 正在重试"][trigger.modelData.listener?.state || 0])
                wrapMode:Text.Wrap;font.pixelSize:12;color:trigger.modelData.listener?.state===3?Design.Theme.warning:Design.Theme.secondary
            }
            Label {
                visible:trigger.modelData.kind===2 && !!trigger.modelData.listener?.detail;Layout.fillWidth:true
                text:Design.UiText.error(trigger.modelData.listener?.detail || "");textFormat:Text.PlainText;wrapMode:Text.Wrap;font.pixelSize:12;color:Design.Theme.warning
            }
            Design.DialogAction {quiet:true;text:Design.UiText.get("讨论配置");onClicked:root.configureRequested(Design.UiText.get("请调整触发配置")+" "+trigger.modelData.id+"（"+trigger.modelData.name+"）。")}
        }
    }
    Label {visible:(root.record.events || []).length>0;Layout.fillWidth:true;text:Design.UiText.get("最近来源事件");font.pixelSize:12;color:Design.Theme.secondary}
    Repeater {
        model:root.record.events || []
        delegate:ColumnLayout {
            id:event
            required property var modelData
            Layout.fillWidth:true;spacing:4
            Label {Layout.fillWidth:true;text:event.modelData.externalId;textFormat:Text.PlainText;elide:Text.ElideMiddle;font.pixelSize:12;color:Design.Theme.text}
            Label {Layout.fillWidth:true;text:Design.UiText.get(["排队中","派发中","执行中","已完成","待核对","已结束","待定位","观察中"][event.modelData.state]);font.pixelSize:12;color:event.modelData.state===4||event.modelData.state===6?Design.Theme.warning:Design.Theme.secondary}
            Label {visible:!!event.modelData.delivery;Layout.fillWidth:true;text:event.modelData.delivery?.detail || "";textFormat:Text.PlainText;wrapMode:Text.Wrap;font.pixelSize:12;color:Design.Theme.secondary}
            Label {visible:event.modelData.takeover===1;Layout.fillWidth:true;text:Design.UiText.get("人工接管中，新消息暂不自动派发。");wrapMode:Text.Wrap;font.pixelSize:12;color:Design.Theme.accent}
            Label {visible:!!event.modelData.result;Layout.fillWidth:true;text:event.modelData.result;textFormat:Text.PlainText;wrapMode:Text.Wrap;maximumLineCount:3;elide:Text.ElideRight;font.pixelSize:12;color:Design.Theme.secondary}
            Design.DialogAction {visible:event.modelData.state===6;quiet:true;text:Design.UiText.get("定位消息");onClicked:eventAction.show(event.modelData,1)}
            Design.DialogAction {visible:event.modelData.state===4;quiet:true;text:Design.UiText.get("核对结果");onClicked:eventAction.show(event.modelData,2)}
            Design.DialogAction {visible:!!event.modelData.route;quiet:true;text:Design.UiText.get(event.modelData.takeover===1?"恢复自动处理":"人工接管");onClicked:eventAction.show(event.modelData,event.modelData.takeover===1?4:3)}
            Design.DialogAction {visible:!!event.modelData.route;quiet:true;text:Design.UiText.get("查看会话");onClicked:{const result=root.router.openRoute(root.controller.currentSessionId,event.modelData.route);failure.text=result.error||""}}
        }
    }
    Design.TriggerEventActionDialog {id:eventAction;router:root.router;onActionCompleted:root.refresh()}
    Label {id:failure;Layout.fillWidth:true;visible:!!text;wrapMode:Text.Wrap;font.pixelSize:12;color:Design.Theme.warning}
}
