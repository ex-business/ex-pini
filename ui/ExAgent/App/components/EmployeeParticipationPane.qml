pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id: root
    property var records: []
    property var projects: []
    property bool hasMore: false
    property int filter: 0
    property string projectId: ""
    signal selected(string task)
    signal closeRequested()
    signal moreRequested()
    readonly property var conversations: {
        const grouped = new Map()
        for (const task of records) {
            if (projectId && task.project !== projectId) continue
            if (filter === 1 && ![0,1,2,3,7,8].includes(task.state)) continue
            const key = task.session || task.id
            if (grouped.has(key)) grouped.get(key).count++
            else grouped.set(key, Object.assign({}, task, {count:1}))
        }
        return Array.from(grouped.values())
    }
    spacing: 12
    RowLayout {
        Layout.fillWidth:true
        Label {text:Design.UiText.get("参与会话");color:Design.Theme.text;font.pixelSize:14;Layout.fillWidth:true}
        Design.IconButton {iconName:"close";tooltip:Design.UiText.get("收起参与会话");onClicked:root.closeRequested()}
    }
    RowLayout {
        Design.DialogAction {text:Design.UiText.get("全部");quiet:root.filter!==0;onClicked:root.filter=0}
        Design.DialogAction {text:Design.UiText.get("待处理");quiet:root.filter!==1;onClicked:root.filter=1}
    }
    Design.DialogSelect {
        Layout.fillWidth:true;model:[{project:"",title:Design.UiText.get("全部项目")}].concat(root.projects)
        textRole:"title";Accessible.name:Design.UiText.get("筛选参与项目")
        onActivated:index=>root.projectId=index>0?root.projects[index-1].project:""
    }
    ListView {
        id:list
        Layout.fillWidth:true;Layout.fillHeight:true;model:root.conversations
        clip:true;reuseItems:true;spacing:12
        ScrollBar.vertical:ScrollBar {}
        Label {anchors.centerIn:parent;visible:!list.count;width:parent.width;text:Design.UiText.get("当前记录中暂无符合条件的会话");wrapMode:Text.Wrap;color:Design.Theme.secondary}
        delegate:ItemDelegate {
            id:entry
            required property var modelData
            width:list.width
            Accessible.name:modelData.title
            Accessible.role:Accessible.Button
            Accessible.onPressAction:root.selected(modelData.id)
            activeFocusOnTab:true
            background:Rectangle {radius:6;color:entry.hovered||entry.visualFocus?Design.Theme.hover:"transparent"}
            contentItem:ColumnLayout {
                spacing:6
                Label {Layout.fillWidth:true;text:entry.modelData.title;textFormat:Text.PlainText;wrapMode:Text.Wrap;color:Design.Theme.text}
                Label {Layout.fillWidth:true;text:root.projects.find(p=>p.project===entry.modelData.project)?.title || entry.modelData.project;elide:Text.ElideRight;color:Design.Theme.secondary;font.pixelSize:12}
                Label {text:Design.UiText.get(["待开始","排队中","正在启动","执行中","已完成","失败","已取消","结果待核对","已阻塞"][entry.modelData.state]||"")+" · "+entry.modelData.count+Design.UiText.get(" 项任务");color:Design.Theme.accent;font.pixelSize:12}
            }
            onClicked:root.selected(modelData.id)
        }
        footer:Design.DialogAction {visible:root.hasMore;text:Design.UiText.get("加载更多记录");onClicked:root.moreRequested()}
    }
}
