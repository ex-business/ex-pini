pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import "NotificationProjection.js" as Projection
import ExAgent.App as Design

ColumnLayout {
    id: root
    required property NotificationCenter center
    property var terminalRows: []
    required property QtObject controller
    property string memberId: ""
    property string projectId: ""
    property int filter: 0
    property bool writable: false
    signal visit(var entry)
    // 全局侧栏关闭后没有外部读数。员工和设置页仍需更新未读数，沿用原有投影。
    readonly property var notices: grouped && !visible ? [] : center.entries
    readonly property var runtimeData: notices.length ? controller.teamRuntime.data : ({})
    readonly property var sessionRows: notices.length ? controller.projects.rows : []
    property bool grouped: false
    property bool drillDown: false
    property string selectedName: ""
    property int scopeRevision: 0
    readonly property var contexts: {
        const revision = runtimeData.revision
        const rows = sessionRows
        const tick = scopeRevision
        return (visible || memberId) && notices.length ? controller.teamRuntime.employeeInboxContexts(notices) : ({})
    }
    readonly property var projected: notices.length
        ? Projection.project(notices, contexts, sessionRows, runtimeData.participations, controller.agent, center, terminalRows)
        : []
    readonly property var scopedEntries: projected.filter(row => {
        if ((memberId || drillDown) && row.employeeId !== memberId) return false
        return !projectId || row.projectId === projectId
    })
    readonly property int unreadCount: scopedEntries.filter(row => !row.read).length
    readonly property var entries: scopedEntries.filter(row => Projection.matches(row, filter))
    readonly property bool summary: grouped && !drillDown
    function showGroups() {
        drillDown = false
        memberId = ""
        selectedName = ""
    }
    // 分组侧栏显示时 notices 已重新读取并触发权限核对，避免可见性信号再次派发相同查询。
    onVisibleChanged: if (visible && !grouped) scopeRevision++
    // 其他窗口可变更任职权限，定时复核可见列表；数据未变化时避免重建滚动项。
    Timer {
        interval: 2000
        running: root.visible && root.notices.length > 0
        repeat: true
        onTriggered: {
            const latest = root.controller.teamRuntime.employeeInboxContexts(root.center.entries)
            if (JSON.stringify(latest) !== JSON.stringify(root.contexts)) root.scopeRevision++
        }
    }
    onFilterChanged: { list.positionViewAtBeginning(); groups.positionViewAtBeginning() }
    onProjectIdChanged: { list.positionViewAtBeginning(); groups.positionViewAtBeginning() }
    // 不从此前缓存的分组直接跳转。点击前再次核对当前项目、会话与员工权限。
    function openEntry(row, toggleRead = false) {
        scopeRevision++
        const current = scopedEntries.find(candidate => candidate.id === row.id)
        if (!current) return
        // 标记也要复核当前权限，避免列表刷新前操作已不可见的请求。
        if (!toggleRead) visit(current)
        else if (writable && current.read === row.read) center.mark(current.id, !current.read)
    }
    spacing: 12
    Design.InterfaceLabel {
        Layout.fillWidth: true
        font.pixelSize: Design.Theme.captionSize
        color: Design.Theme.secondary
        wrapMode: Text.Wrap
        visible: root.filter === 4 || root.drillDown || !!root.memberId
        text: Design.UiText.get(root.filter === 4 ? "已处理的请求移出待参与，仍可回到原会话查看处理记录。" :
            "同一请求只显示最新提醒。打开后标为已读，仍可在「待参与」中找到。")
    }
    // 英文和窄侧栏按文字宽度自然换行，筛选项仍保留完整的键盘焦点和点击区。
    Flow {
        Layout.fillWidth: true
        spacing: 4
        Repeater {
            model: ["全部", "待参与", "未读", "已读", "已处理"]
            delegate: Design.WorkbenchTab {
                required property int index
                required property string modelData
                checked: root.filter === index
                text: Design.UiText.get(modelData)
                onClicked: root.filter = index
                Accessible.name: text
            }
        }
    }
    Design.NotificationGroups {
        id: groups
        visible: root.summary
        Layout.fillWidth: true; Layout.fillHeight: true
        model: visible ? Projection.group(root.entries) : []
        onSelected: (member, name) => {
            root.memberId = member
            root.selectedName = name
            root.drillDown = true
            list.positionViewAtBeginning()
        }
    }
    ListView {
        id: list
        visible: !root.summary
        Layout.fillWidth:true; Layout.fillHeight:true
        model:visible ? root.entries : []; clip:true; reuseItems:true; spacing:8
        ScrollBar.vertical:ScrollBar {}
        Design.InterfaceLabel {anchors.centerIn:parent;visible:!list.count;text:Design.UiText.get("暂无符合条件的通知");color:Design.Theme.secondary}
        delegate: RowLayout {
            id: row
            required property var modelData
            width:list.width; spacing:8
            Rectangle {implicitWidth:6;implicitHeight:6;radius:3;color:Design.Theme.accent;opacity:row.modelData.read?0:1;Layout.alignment:Qt.AlignTop;Layout.topMargin:16}
            ItemDelegate {
                id: notice
                Layout.fillWidth:true; Layout.minimumWidth:0
                Accessible.name:row.modelData.title
                Accessible.role:Accessible.Button
                Accessible.onPressAction:root.openEntry(row.modelData)
                activeFocusOnTab:true
                background:Rectangle {radius:Design.Theme.controlRadius;color:notice.hovered||notice.visualFocus?Design.Theme.hover:"transparent"}
                contentItem:ColumnLayout {
                    spacing:4
                    Design.InterfaceLabel {Layout.fillWidth:true;text:row.modelData.title;textFormat:Text.PlainText;wrapMode:Text.Wrap;font.weight:Font.Medium;color:Design.Theme.text}
                    Design.InterfaceLabel {
                        Layout.fillWidth:true;textFormat:Text.PlainText;elide:Text.ElideRight;font.pixelSize:Design.Theme.captionSize;color:Design.Theme.secondary
                        // 会话名与通知标题相同时省去重复摘要，保留原数据与跳转身份。
                        visible: text.trim() !== String(row.modelData.title || "").trim()
                        text:[row.modelData.projectTitle, row.modelData.sessionTitle || Design.UiText.get(row.modelData.terminal?"工作区终端":"原会话当前不可用")].filter(Boolean).join(" · ")
                    }
                    Design.InterfaceLabel {font.pixelSize:Design.Theme.captionSize;color:Design.Theme.secondary;text:Qt.formatDateTime(new Date(row.modelData.time),"MM-dd hh:mm")+" · "+Design.UiText.get(row.modelData.handled ? "已处理" : row.modelData.pending ? "待参与" : ["","活动","已完成","执行失败","已停止","结果待核对"][row.modelData.category]||"活动")}
                }
                onClicked:root.openEntry(row.modelData)
            }
            Design.IconButton {
                iconName:row.modelData.read?"bell":"check";enabled:root.writable
                tooltip:Design.UiText.get(row.modelData.read?"标为未读":"标为已读")
                onClicked:root.openEntry(row.modelData, true)
            }
        }
    }
}
