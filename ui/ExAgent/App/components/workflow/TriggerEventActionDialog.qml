pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Design.WorkbenchDialog {
    id:root
    required property var router
    property var event:({})
    property int operation:0
    property string failure:""
    signal actionCompleted()
    title:Design.UiText.get(operation===1?"定位来源消息":operation===2?"核对派发结果":operation===3?"人工接管":"恢复自动处理")
    sizeClass:Design.WorkbenchDialog.Compact
    modal:true
    anchors.centerIn:Overlay.overlay
    function show(record,action) {event=record;operation=action;failure="";value.text="";open()}
    contentItem:ColumnLayout {
        spacing:12
        Label {
            Layout.fillWidth:true;wrapMode:Text.Wrap;font.pixelSize:Design.Theme.bodySize;color:Design.Theme.secondary
            text:Design.UiText.get(root.operation===1?"填写已核实的业务对象标识。消息随后按原规则排队，不能仅凭昵称关联。":root.operation===2?"填写已人工核对的执行结果。此操作结束待核对事件并保留记录，不会自动重放。":root.operation===3?"接管后新来源消息保留排队，你可以在原会话回复。正在执行的任务须先结束。":"恢复后继续处理保留的排队消息，不重放已处理事件。")
        }
        Design.DialogTextArea {id:value;visible:root.operation<=2;Layout.fillWidth:true;Layout.fillHeight:true;placeholderText:Design.UiText.get(root.operation===1?"业务对象标识":"核对说明");Accessible.name:placeholderText}
        Label {visible:!!root.failure;Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.error(root.failure);color:Design.Theme.danger;font.pixelSize:Design.Theme.captionSize}
        Item {visible:root.operation>2;Layout.fillHeight:true}
    }
    footer:Design.WorkbenchDialogActions {
        primaryText:Design.UiText.get("确认")
        onPrimaryRequested: {
            const ok=root.operation===1?root.router.resolve(root.event.id,value.text):root.operation===2?root.router.acknowledge(root.event.id,value.text):root.router.takeOver(root.event.route,root.operation===3?1:0);
            root.failure=ok?"":root.router.error;
            if(ok){root.close();root.actionCompleted()}
        }
        onCancelled:root.close()
    }
}
