pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ListView {
    id: root
    property var employees: []
    property var projects: []
    property string selectedId: ""
    property string selectedTask: ""
    property string selectedConversation: ""
    property string scopeKey: ""
    property var loadConversations: null
    property var branches: ({})
    property var expanded: ({})
    property var rows: []
    signal selected(string member)
    signal conversationSelected(string member, string task)
    readonly property int employeeRow: 0
    readonly property int conversationRow: 1
    readonly property int moreRow: 2
    readonly property int noticeRow: 3

    // 只读取展开员工的分页记录；同一会话的多个任务合并，原始任务标识用于既有详情入口。
    function fetch(member, more) {
        if (!loadConversations) return
        const previous = branches[member] || {items:[], next:""}
        const response = loadConversations(member, more ? previous.next : "")
        if (response.error) {
            const copy = Object.assign({}, branches)
            copy[member] = {items:[], next:"", error:response.error}
            branches = copy
            rebuild()
            return
        }
        const merged = new Map((more || previous.paged ? previous.items : []).map(t => [t.id,t]))
        for (const task of response.items || []) merged.set(task.id, task)
        const copy = Object.assign({}, branches)
        copy[member] = {items:Array.from(merged.values()).sort((a,b) => b.createdAt.localeCompare(a.createdAt) || b.id.localeCompare(a.id)),
            next:more || !previous.paged ? response.next || "" : previous.next,
            paged:more || previous.paged || false, error:""}
        branches = copy
        rebuild()
    }
    function rebuild() {
        const next = []
        for (const employee of employees) {
            const member = employee.id
            next.push({kind:employeeRow, member:member, employee:employee, title:employee.name, subtitle:employee.position})
            if (!expanded[member]) continue
            const branch = branches[member]
            if (!branch) continue
            const grouped = new Map()
            for (const task of branch.items) {
                const key = task.project+":"+(task.session || task.id)
                if (!grouped.has(key)) grouped.set(key, task)
            }
            for (const task of grouped.values()) next.push({kind:conversationRow, member:member, task:task.id, conversation:task.project+":"+(task.session || task.id),
                title:task.title, subtitle:projects.find(p => p.project===task.project)?.title || task.project})
            if (branch.error) next.push({kind:noticeRow, member:member, title:Design.UiText.get("重新加载会话"), subtitle:Design.UiText.error(branch.error)})
            else if (!grouped.size) next.push({kind:noticeRow, member:member, title:Design.UiText.get("暂无参与会话"), subtitle:""})
            if (branch.next) next.push({kind:moreRow, member:member, title:Design.UiText.get("加载更多会话"), subtitle:""})
        }
        // 内容未变时保留模型，避免状态刷新重建树行并打断键盘定位。
        if (JSON.stringify(rows)===JSON.stringify(next)) return
        const current = rows[currentIndex]
        rows = next
        if (current) currentIndex=rows.findIndex(r=>r.kind===current.kind&&r.member===current.member&&r.task===current.task)
    }
    function reveal(member) {
        // 从成员面板返回时定位对应员工，不改变其展开状态。
        const index=rows.findIndex(r=>r.kind===employeeRow && r.member===member)
        if(index<0)return
        currentIndex=index
        positionViewAtIndex(index,ListView.Contain)
    }
    function expand(member) {
        if (!member) return
        expanded = Object.assign({}, expanded, {[member]:true})
        if (!branches[member]) fetch(member,false)
        else rebuild()
    }
    function toggle(member) {
        if (!expanded[member]) {expand(member);return}
        expanded = Object.assign({}, expanded, {[member]:false})
        rebuild()
    }
    function activate(row) {
        if (row.kind===employeeRow) selected(row.member)
        else if (row.kind===conversationRow) conversationSelected(row.member,row.task)
        else fetch(row.member,row.kind===moreRow)
    }
    function refreshExpanded() {
        // 合并短时间的运行状态事件，避免每个事件都扫描所有员工历史。
        refreshTimer.restart()
    }
    onSelectedIdChanged:if(selectedId && !Object.keys(expanded).length)expand(selectedId)
    onEmployeesChanged:{
        rebuild()
        // 筛选切换后重新核对展开的会话，防止长期显示旧的分页快照。
        if(employees.some(e=>expanded[e.id])) refreshExpanded()
    }
    onProjectsChanged:rebuild()
    onScopeKeyChanged:{branches=({});rebuild();refreshExpanded()}
    Component.onCompleted:expand(selectedId)
    Timer {
        id:refreshTimer;interval:160
        onTriggered:{for(const employee of root.employees)if(root.expanded[employee.id])root.fetch(employee.id,false)}
    }
    clip:true;reuseItems:true;cacheBuffer:200;spacing:8;model:rows
    ScrollBar.vertical:ScrollBar {}
    Design.InterfaceLabel {anchors.centerIn:parent;visible:!root.count;width:parent.width;text:Design.UiText.get("没有匹配的数字员工");wrapMode:Text.Wrap;color:Design.Theme.secondary}
    Keys.onPressed:event=>{
        if (!count) return
        if (currentIndex<0) currentIndex=0
        const row=rows[Math.max(0,currentIndex)]
        if(event.key===Qt.Key_Right){if(row.kind===employeeRow){if(!expanded[row.member])expand(row.member);else if(currentIndex+1<count)currentIndex++}event.accepted=true}
        else if(event.key===Qt.Key_Left){if(row.kind===employeeRow && expanded[row.member])toggle(row.member);else if(row.kind!==employeeRow)currentIndex=rows.findIndex(r=>r.kind===employeeRow&&r.member===row.member);event.accepted=true}
        else if(event.key===Qt.Key_Return || event.key===Qt.Key_Enter){activate(row);event.accepted=true}
    }
    delegate:ItemDelegate {
        id:entry
        required property var modelData
        required property int index
        readonly property bool employee:modelData.kind===root.employeeRow
        width:root.width;implicitHeight:employee?52:modelData.kind===root.conversationRow||!!modelData.subtitle?50:36
        leftPadding:employee?0:38;rightPadding:8;topPadding:employee ? 6 : 5;bottomPadding:topPadding
        activeFocusOnTab:true
        onActiveFocusChanged:if(activeFocus)root.currentIndex=index
        Accessible.role:Accessible.Button
        Accessible.name:modelData.title+(modelData.subtitle?" · "+modelData.subtitle:"")
        Accessible.onPressAction:root.activate(modelData)
        onClicked:{root.currentIndex=index;root.forceActiveFocus(Qt.MouseFocusReason);root.activate(modelData)}
        ToolTip.visible:hovered && (titleText.truncated || detailText.truncated)
        ToolTip.text:Accessible.name
        ToolTip.delay:500
        background:Rectangle {
            x:entry.employee?28:0
            // 独立选择页保留整行点击区域，选中底色只覆盖员工身份，长名称按实际宽度延伸。
            width:entry.employee ? Math.min(entry.width-x, Math.max(208, 54 + Math.max(titleText.implicitWidth,detailText.implicitWidth))) : entry.width
            radius:Design.Theme.controlRadius
            color:(entry.employee?root.selectedId===entry.modelData.member&&(!root.selectedTask||!root.expanded[entry.modelData.member]):(root.selectedTask===entry.modelData.task || root.selectedConversation===entry.modelData.conversation)&&root.selectedId===entry.modelData.member)?Design.Theme.selected:entry.hovered||entry.visualFocus?Design.Theme.hover:"transparent"
            border.color:entry.visualFocus?Design.Theme.accent:"transparent"
        }
        contentItem:RowLayout {
            spacing:6
            Design.IconButton {
                visible:entry.employee;Layout.preferredWidth:28;Layout.preferredHeight:32
                iconName:root.expanded[entry.modelData.member]?"down":"right"
                tooltip:Design.UiText.get(root.expanded[entry.modelData.member]?"收起会话":"展开会话")+" · "+entry.modelData.title
                onClicked:{root.currentIndex=entry.index;root.toggle(entry.modelData.member);root.forceActiveFocus(Qt.MouseFocusReason)}
                onActiveFocusChanged:if(activeFocus)root.currentIndex=entry.index
            }
            Rectangle {
                visible:entry.employee;implicitWidth:24;implicitHeight:24;radius:12;color:Design.Theme.selected
                Design.DefaultAvatar { anchors.fill: parent; identity: entry.modelData.title }
            }
            ColumnLayout {
                Layout.fillWidth:true;spacing:0
                Design.InterfaceLabel {id:titleText;Layout.fillWidth:true;Layout.minimumWidth:0;text:entry.modelData.title;textFormat:Text.PlainText;elide:Text.ElideRight;font.pixelSize:Design.Theme.bodySize;font.weight:entry.employee?Font.Medium:Font.Normal;color:Design.Theme.text}
                Design.InterfaceLabel {id:detailText;visible:!!entry.modelData.subtitle;Layout.fillWidth:true;Layout.minimumWidth:0;text:entry.modelData.subtitle;textFormat:Text.PlainText;elide:Text.ElideRight;color:Design.Theme.secondary;font.pixelSize:Design.Theme.captionSize}
            }
            Rectangle {visible:entry.employee&&entry.modelData.employee.active>0;implicitWidth:6;implicitHeight:6;radius:3;color:Design.Theme.accent}
        }
    }
}
