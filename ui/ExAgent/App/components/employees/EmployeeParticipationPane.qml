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
    required property string memberId
    required property string scope
    required property string position
    required property string loadError
    signal retryRequested()
    readonly property var options: [{project:"",title:Design.UiText.get("全部项目")}].concat(projects)
    // 过滤仅作用于当前员工已读取的记录，不切换会话身份，也不修改项目授权。
    function reset() {filter=0; projectId=""; if(list) list.positionViewAtBeginning()}
    onMemberIdChanged:reset()
    onScopeChanged:reset()
    onProjectsChanged:if(projectId && !projects.some(p=>p.project===projectId))projectId=""
    // 先呈现待跟进项，全部记录仍可按项目查阅。
    property int filter: 0
    onFilterChanged: if(list) list.positionViewAtBeginning()
    onProjectIdChanged: if(list) list.positionViewAtBeginning()
    property string projectId: ""
    signal selected(string task)
    signal closeRequested()
    signal moreRequested()
    readonly property var conversations: {
        const grouped = new Map()
        for (const task of records) {
            if (projectId && task.project !== projectId) continue
            if (filter === 1 && ![0,1,2,3,7,8].includes(task.state)) continue
            const key = task.project + ":" + (task.session || task.id)
            const previous=grouped.get(key)
            if (!previous || task.updatedAt>previous.updatedAt)
                grouped.set(key,Object.assign({},task,{count:(previous?.count || 0)+1}))
            else previous.count++
        }
        return Array.from(grouped.values()).sort((a,b)=>b.updatedAt.localeCompare(a.updatedAt))
    }
    spacing: 12
    Design.ConversationContextHeading {
        Layout.fillWidth:true; title:Design.UiText.get("参与会话")
        onCloseRequested:root.closeRequested()
    }
    RowLayout {
        id: filters
        Layout.fillWidth: true
        spacing: 8
        Design.SidebarModeButton {
            Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.minimumWidth: 0
            captionSize: Design.Theme.captionSize
            text: Design.UiText.get("全部")
            checked: root.filter === 0
            onClicked: root.filter = 0
        }
        Design.SidebarModeButton {
            Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.minimumWidth: 0
            captionSize: Design.Theme.captionSize
            text: Design.UiText.get("待处理")
            checked: root.filter === 1
            onClicked: root.filter = 1
        }
        // 项目范围固定时不重复提供筛选。下拉面板向左展开，保留完整的项目选项。
        Design.DialogSelect {
            id: projectFilter
            visible: !root.scope
            Layout.preferredWidth: 76; Layout.minimumWidth: 0
            Layout.preferredHeight: 32
            font.family: Design.Theme.font; font.pixelSize: Design.Theme.captionSize
            leftPadding: 6; rightPadding: 26
            model: root.options
            textRole: "title"
            currentIndex: Math.max(0, root.options.findIndex(p => p.project === root.projectId))
            displayText: root.projectId ? currentText : Design.UiText.get("项目")
            Accessible.name: Design.UiText.get("筛选参与项目")
            Accessible.description: currentText
            popupWidth: filters.width
            popup.x: projectFilter.width - projectFilter.popupWidth
            onActivated: index => root.projectId = root.options[index].project
        }
    }
    Design.InterfaceLabel {
        visible:!!root.loadError
        Layout.fillWidth:true;wrapMode:Text.Wrap
        color:Design.Theme.warning;text:Design.UiText.error(root.loadError)
    }
    Design.DialogAction {
        visible:!!root.loadError
        text:Design.UiText.get("重新加载会话")
        onClicked:root.retryRequested()
    }
    ListView {
        id:list
        Layout.fillWidth:true;Layout.fillHeight:true;model:root.conversations
        clip:true;reuseItems:true;spacing:12
        ScrollBar.vertical:ScrollBar {}
        Design.InterfaceLabel {anchors.centerIn:parent;visible:!root.loadError && !list.count && !root.hasMore;width:parent.width;text:Design.UiText.get("当前记录中暂无符合条件的会话");wrapMode:Text.Wrap;color:Design.Theme.secondary}
        delegate:ItemDelegate {
            id:entry
            required property var modelData
            width:list.width
            horizontalPadding: 0; verticalPadding: 10
            ToolTip.visible: hovered
            ToolTip.text: "<span>" + Accessible.name.replace(/&/g, "&amp;").replace(/</g, "&lt;") + "</span>"
            readonly property string projectName:root.projects.find(p=>p.project===modelData.project)?.title || Design.UiText.get("项目不可用")
            readonly property string updated:Qt.formatDateTime(new Date(modelData.updatedAt),"yyyy-MM-dd hh:mm")
            Accessible.name:modelData.title+" · "+projectName+" · "+updated
            Accessible.role:Accessible.Button
            Accessible.onPressAction:root.selected(modelData.id)
            activeFocusOnTab:true
            background:Rectangle {radius: Design.Theme.controlRadius;color:entry.hovered||entry.visualFocus?Design.Theme.hover:"transparent"}
            contentItem:ColumnLayout {
                spacing:4
                Design.InterfaceLabel {Layout.fillWidth:true;text:entry.modelData.title;textFormat:Text.PlainText;wrapMode:Text.Wrap;maximumLineCount:2;elide:Text.ElideRight;font.pixelSize:Design.Theme.bodySize;color:Design.Theme.text}
                Design.InterfaceLabel {Layout.fillWidth:true;text:[entry.projectName,root.position].filter(Boolean).join(" · ");textFormat:Text.PlainText;elide:Text.ElideRight;color:Design.Theme.secondary;font.pixelSize:Design.Theme.captionSize}
                Design.InterfaceLabel {Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get(["待开始","排队中","正在启动","执行中","已完成","失败","已取消","结果待核对","已阻塞"][entry.modelData.state]||"")+" · "+entry.modelData.count+Design.UiText.get(" 项任务")+" · "+entry.updated.slice(5);color:Design.Theme.accent;font.pixelSize:Design.Theme.captionSize}
            }
            onClicked:root.selected(modelData.id)
        }
        footer:ColumnLayout {
            width:list.width
            Design.InterfaceLabel {
                visible:!list.count && root.hasMore
                Layout.fillWidth:true;wrapMode:Text.Wrap
                text:Design.UiText.get("当前记录中暂无符合条件的会话");color:Design.Theme.secondary
            }
            Design.DialogAction {visible:root.hasMore;text:Design.UiText.get("加载更多记录");onClicked:root.moreRequested()}
        }
    }
}
