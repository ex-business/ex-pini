pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "NodeDocumentPresentation.js" as Presentation
// 每次只阅读一份执行成果；原文保持可查，批注固定到任务和内容摘要。
Item {
    id: dialog
    required property var controller
    property string releaseId: ""
    property string taskId: ""
    property var document: ({})
    property string failure: ""
    property bool showFiles:true
    property bool raw: false
    property bool filesExpanded: false
    property bool notesExpanded: false
    readonly property string displaySource: raw ? (document.source || "") : Presentation.format(document.source || "", text => Design.UiText.get(text))
    signal executionRequested(string task)
    signal refreshRequested()
    onTaskIdChanged: {raw=false;filesExpanded=false;notesExpanded=false;if(quote)quote.clear();if(comment)comment.text="";failure=""}
    Connections {target: dialog.controller.teamRuntime; function onChanged(){ if(dialog.visible)dialog.refreshRequested() }}
    ScrollView {
        anchors.fill:parent
        id: body;contentWidth: availableWidth;clip: true
        ColumnLayout {
            width: body.availableWidth;spacing: 14
            RowLayout {
                Layout.fillWidth: true;spacing: 8
                Label {Layout.fillWidth:true;text:Design.UiText.get("节点成果");color:Design.Theme.muted;font.pixelSize:12}
                Design.IconButton {iconName:"copy";tooltip:Design.UiText.get("复制文档");onClicked:dialog.controller.copyText(dialog.document.source || "")}
                Design.IconButton {id:options;iconName:"dots";tooltip:Design.UiText.get("文档操作");onClicked:documentMenu.popup(options,0,options.height)}
            }
            Design.ProjectTaskResult { visible: !dialog.raw; Layout.fillWidth: true;controller: dialog.controller;identity: dialog.taskId + ":" + dialog.document.digest + ":" + dialog.raw;source: dialog.displaySource }
            TextArea {
                visible: dialog.raw; Layout.fillWidth: true; readOnly: true; selectByMouse: true
                text: dialog.document.source || ""; textFormat: TextEdit.PlainText; wrapMode: TextEdit.Wrap
                color: Design.Theme.text; font.family: Design.Theme.monoFont
                background: Rectangle {color: Design.Theme.surface;radius: Design.Theme.controlRadius}
            }
            Rectangle {Layout.fillWidth:true;implicitHeight:1;color:Design.Theme.border}
            Flow {
                Layout.fillWidth:true;spacing:8
                Design.DialogAction {visible:dialog.showFiles;quiet:true;text:Design.UiText.format("交付文件 %1",[(dialog.document.outputs?.items || []).length]);onClicked:dialog.filesExpanded=!dialog.filesExpanded}
                Design.DialogAction {quiet:true;text:Design.UiText.format("批注 %1",[(dialog.document.annotations || []).length]);onClicked:dialog.notesExpanded=!dialog.notesExpanded}
            }
            ColumnLayout {
                visible:dialog.showFiles && dialog.filesExpanded;Layout.fillWidth:true;spacing:8
            Repeater {
                model: dialog.document.outputs?.items || []
                delegate: Design.DialogAction {
                    required property var modelData
                    quiet:true; text: Design.UiText.get(modelData.title) + " · " + modelData.file
                    onClicked: Qt.openUrlExternally(modelData.url)
                }
            }
            }
            Label { visible: !!dialog.document.outputs?.missing?.length; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("部分引用文件不存在或不在授权目录，未作为交付产物收集。"); color: Design.Theme.warning }
            ColumnLayout {
                visible:dialog.notesExpanded;Layout.fillWidth:true;spacing:12
                Label {Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get("批注绑定此执行成果；不会自动发给 Agent 或放行审批。");color:Design.Theme.secondary;font.pixelSize:12}
            Rectangle { Layout.fillWidth: true;implicitHeight: 1;color: Design.Theme.border }
            Label { text: Design.UiText.get("文档批注");color: Design.Theme.text;font.bold: true }
            Repeater {
                model: dialog.document.annotations || []
                delegate: ColumnLayout {
                    required property var modelData
                    Layout.fillWidth: true;spacing: 6
                    Label { visible: !!parent.modelData.quote;Layout.fillWidth: true;textFormat: Text.PlainText;wrapMode: Text.Wrap;text: parent.modelData.quote;color: Design.Theme.secondary }
                    TextArea { Layout.fillWidth: true;readOnly: true;selectByMouse: true;wrapMode: TextEdit.Wrap;textFormat: TextEdit.PlainText;text: parent.modelData.text;color: Design.Theme.text;background: Rectangle {color: Design.Theme.surface;radius: Design.Theme.controlRadius} }
                    Label { text: parent.modelData.createdAt;color: Design.Theme.muted;font.pixelSize: 12 }
                }
            }
            Design.DialogInput { id: quote;Layout.fillWidth: true;maximumLength: 1000;placeholderText: Design.UiText.get("引用原文（可选，粘贴需要批注的片段）");Accessible.name: placeholderText }
            Design.DialogTextArea { id: comment;Layout.fillWidth: true;Layout.preferredHeight: 100;placeholderText: Design.UiText.get("批注内容"); Accessible.name: Design.UiText.get("批注内容") }
            Design.DialogAction {
                text: Design.UiText.get("添加批注");enabled: !!comment.text.trim() && comment.text.length<=2000 && dialog.controller.teamRuntime.writable
                onClicked: {
                    if(dialog.controller.teamRuntime.annotateProjectDocument({release:dialog.releaseId,task:dialog.taskId,digest:dialog.document.digest,quote:quote.text,text:comment.text.trim()})) {
                        dialog.refreshRequested();quote.clear();comment.text="";dialog.failure=""
                    }else dialog.failure=dialog.controller.teamRuntime.versionError
                }
            }
            Label { visible: !!dialog.failure;Layout.fillWidth: true;wrapMode: Text.Wrap;text: Design.UiText.error(dialog.failure);color: Design.Theme.warning }
            }
        }
    }
    Design.ContextMenu {
        id:documentMenu
        Design.ContextMenuItem {text:Design.UiText.get(dialog.raw?"排版阅读":"查看原文");onTriggered:dialog.raw=!dialog.raw}
        Design.ContextMenuItem {text:Design.UiText.get("查看执行");onTriggered:{dialog.executionRequested(dialog.taskId)}}
    }
}
