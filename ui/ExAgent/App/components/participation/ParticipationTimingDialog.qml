pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Design.WorkbenchDialog {
    id:root
    required property var runtime
    property var request:({})
    property string failure:""
    title:Design.UiText.get("等待与提醒")
    sizeClass:Design.WorkbenchDialog.Compact
    modal:true
    anchors.centerIn:Overlay.overlay
    onOpened:{remind.text=String((request.attention?.remindSeconds||900)/60);escalate.text=String((request.attention?.escalateSeconds||3600)/60);failure=""}
    contentItem:ColumnLayout {
        spacing:12
        Label {Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get("从请求创建时计时，提醒一次后升级负责人。超时不会自动通过，其他独立分支继续执行。");color:Design.Theme.secondary;font.pixelSize:Design.Theme.bodySize}
        Label {text:Design.UiText.get("提醒时间（分钟）");color:Design.Theme.text}
        Design.DialogInput {id:remind;Layout.fillWidth:true;inputMethodHints:Qt.ImhDigitsOnly;Accessible.name:Design.UiText.get("提醒时间（分钟）")}
        Label {text:Design.UiText.get("升级时间（分钟）");color:Design.Theme.text}
        Design.DialogInput {id:escalate;Layout.fillWidth:true;inputMethodHints:Qt.ImhDigitsOnly;Accessible.name:Design.UiText.get("升级时间（分钟）")}
        Label {visible:!!root.failure;Layout.fillWidth:true;text:Design.UiText.error(root.failure);wrapMode:Text.Wrap;color:Design.Theme.danger}
        Item {Layout.fillHeight:true}
    }
    footer:Design.WorkbenchDialogActions {
        primaryText:Design.UiText.get("保存")
        onPrimaryRequested:{
            const first=Number(remind.text)*60,last=Number(escalate.text)*60;
            if(!Number.isInteger(first)||!Number.isInteger(last)){root.failure="请输入有效的提醒与升级时间。";return}
            if(root.runtime.configureParticipationTiming(root.request.id,first,last))root.close();
            else root.failure=root.runtime.error;
        }
        onCancelled:root.close()
    }
}
