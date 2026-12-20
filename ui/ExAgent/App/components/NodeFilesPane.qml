pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
// 产物目录按执行和内容摘要冻结，独立只读控制器不改变主工作区及编辑器。
ColumnLayout {
    id:root
    required property var controller
    property var files:[]
    property int selected:0
    property string taskId:""
    onTaskIdChanged:{selected=0;Qt.callLater(openFile)}
    readonly property var file:files[selected] || ({})
    onFilesChanged: {if(selected>=files.length)selected=0;Qt.callLater(openFile)}
    onSelectedChanged:Qt.callLater(openFile)
    // 消息中的成果链接明确选择文件，避免内部列表选择破坏外部属性绑定。
    function selectFile(index){if(index>=0 && index<files.length){selected=index;Qt.callLater(openFile)}}
    function openFile(){if(preview && file.directory && file.file){preview.bindReadOnlyFolder(file.directory);preview.previewWorkspaceFile(file.file)}}
    WorkspaceController {id:preview}
    spacing:12
    Label {visible:!root.files.length;text:Design.UiText.get("此节点尚无交付文件");color:Design.Theme.secondary}
    SplitView {
        handle: Design.ConversationReadingArea.Divider {}
        visible:root.files.length>0;Layout.fillWidth:true;Layout.fillHeight:true
        orientation:width<680?Qt.Vertical:Qt.Horizontal
        ScrollView {
            SplitView.preferredWidth:230;SplitView.preferredHeight:150;clip:true;contentWidth:availableWidth
            ColumnLayout {width:parent.availableWidth;spacing:6
                Repeater {model:root.files
                    delegate:Design.DialogAction {required property int index;required property var modelData;Layout.fillWidth:true;text:modelData.file;primary:index===root.selected;quiet:index!==root.selected;onClicked:root.selected=index}
                }
            }
        }
        ColumnLayout {
            SplitView.fillWidth:true;SplitView.fillHeight:true
            Label {Layout.fillWidth:true;text:root.file.file || "";textFormat:Text.PlainText;elide:Text.ElideMiddle;color:Design.Theme.secondary}
            Design.FilePreview {Layout.fillWidth:true;Layout.fillHeight:true;workspace:preview;controller:root.controller;onCurrentPluginChanged:{if(currentPlugin && preview.viewer.id==="markdown")currentPlugin.viewMode=2}}
        }
    }
}
