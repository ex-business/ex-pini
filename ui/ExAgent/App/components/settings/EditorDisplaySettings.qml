pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
Design.WorkbenchDialog {
    id: dialog
    title: "编辑器显示"
    modal:true;parent:Overlay.overlay;anchors.centerIn:parent
    property int draftSize:13
    property int draftWrap:0
    property int expected:0
    property string failure
    function begin() {
        EditorDisplayPreferences.reload()
        const values=EditorDisplayPreferences.values
        draftSize=values.fontSize;draftWrap=values.wrapMode;expected=values.revision
        failure=EditorDisplayPreferences.error;open()
    }
    contentItem: ScrollView {
        id: view;clip:true;contentWidth:availableWidth
        implicitHeight:Math.min(body.implicitHeight,dialog.maximumBodyHeight)
        ColumnLayout {
        id:body;width:view.availableWidth;spacing:12
        Design.InterfaceLabel {Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get("全局编辑显示，保存后应用于普通及大文件编辑器；不修改文件内容或语言服务。");color:Design.Theme.secondary}
        Design.ConfigurationValueHeader {Layout.fillWidth:true;title:"编辑器字号";detail:dialog.draftSize+" px";canReset:dialog.draftSize!==13;onResetRequested:dialog.draftSize=13}
        Slider {Layout.fillWidth:true;from:10;to:24;stepSize:1;value:dialog.draftSize;Accessible.name:Design.UiText.get("编辑器字号");onMoved:dialog.draftSize=Math.round(value)}
        Design.InterfaceLabel {text:Design.UiText.get("自动换行")}
        Design.DialogSelect {Layout.fillWidth:true;translateOptions:true;model:["不换行","按编辑区宽度换行"];currentIndex:dialog.draftWrap;onActivated:dialog.draftWrap=currentIndex}
        Design.InterfaceLabel {Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get("换行仅影响显示，不会向文件插入换行符。等宽字体沿用当前主题。");color:Design.Theme.secondary}
        Design.InterfaceLabel {Layout.fillWidth:true;visible:!!dialog.failure;wrapMode:Text.Wrap;textFormat:Text.PlainText;text:Design.UiText.get(dialog.failure);color:Design.Theme.danger}
    }
    }
    footer:Design.WorkbenchDialogActions {
        primaryText:"保存设置";onCancelled:dialog.close()
        onPrimaryRequested:{dialog.failure=EditorDisplayPreferences.save(dialog.draftSize,dialog.draftWrap,dialog.expected);if(!dialog.failure)dialog.close()}
    }
}
