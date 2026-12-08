pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

ColumnLayout {
    id:root
    required property ChatController controller
    required property NotificationCenter center
    property string projectId:""
    property string failure:""
    signal visit(var entry)
    signal backRequested()
    spacing:16
    RowLayout {
        Layout.fillWidth:true
        Label {text:Design.UiText.get("通知");font.pixelSize:18;font.weight:Font.DemiBold;color:Design.Theme.text;Layout.fillWidth:true}
        Design.DialogAction {text:Design.UiText.get("返回工作台");quiet:true;onClicked:root.backRequested()}
    }
    Label {Layout.fillWidth:true;text:Design.UiText.get("查看协作消息与运行结果，点击事项返回原会话处理。");color:Design.Theme.secondary;wrapMode:Text.Wrap}
    Label {visible:!!root.failure;Layout.fillWidth:true;text:root.failure;color:Design.Theme.warning;wrapMode:Text.Wrap}
    Design.DialogSelect {
        id:projects
        Layout.fillWidth:true
        readonly property var choices:[{project:"",title:Design.UiText.get("全部项目")}].concat(root.controller.projects.rows.filter(p=>p.kind===ProjectNavigator.ProjectRow))
        model:choices;textRole:"title";Accessible.name:Design.UiText.get("通知项目筛选")
        onActivated:index=>root.projectId=choices[index].project
    }
    Design.NotificationFeed {
        Layout.fillWidth:true;Layout.fillHeight:true
        controller:root.controller;center:root.center;projectId:root.projectId
        writable:root.controller.projects.writable
        onVisit:entry=>root.visit(entry)
    }
}
