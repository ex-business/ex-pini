pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
ListView {
    id:root
    property var records:[]
    property string selectedId:""
    property var projects:[]
    property bool hasMore:false
    signal selected(string task)
    signal moreRequested()
    model:records;clip:true;reuseItems:true;spacing:8;cacheBuffer:300
    ScrollBar.vertical:ScrollBar {}
    delegate:Design.ProjectEntryCard {
        required property var modelData
        width:ListView.view.width
        title:modelData.title
        detail:(root.projects.find(p=>p.project===modelData.project)?.title || "")+" · "+Qt.formatDateTime(new Date(modelData.createdAt),"MM-dd hh:mm")+" · "+Design.UiText.get(modelData.verification===3?"验证证据不足":modelData.rework===1?"需返工":["待开始","排队中","正在启动","执行中","已完成","失败","已取消","结果待核对","已阻塞"][modelData.state] || "")
        checked:root.selectedId===modelData.id;iconName:"history"
        onClicked:root.selected(modelData.id)
    }
    footer:Design.DialogAction {visible:root.hasMore;text:Design.UiText.get("加载更多记录");onClicked:root.moreRequested()}
}
