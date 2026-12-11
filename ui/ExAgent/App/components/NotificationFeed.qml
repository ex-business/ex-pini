pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

ColumnLayout {
    id: root
    required property NotificationCenter center
    required property ChatController controller
    property string memberId: ""
    property string projectId: ""
    property int filter: 0
    property bool writable: false
    signal visit(var entry)
    readonly property var runtimeData: controller.teamRuntime.data
    readonly property var sessionRows: controller.projects.rows
    readonly property var contexts: {
        const revision = runtimeData.revision
        const rows = sessionRows
        return controller.teamRuntime.employeeNotificationContexts()
    }
    readonly property var scopedEntries: center.entries.filter(row => {
        const context = root.contexts[(row.session || "") + "/" + (row.run || "")] || root.contexts[row.session] || ({})
        if (memberId && context.member !== memberId) return false
        const session = sessionRows.find(s => s.session === row.session)
        if (projectId && (context.project || session?.project) !== projectId) return false
        return true
    })
    // 入口未读数只跟随员工和项目范围，不能被列表里的“已读”等筛选清零。
    readonly property int unreadCount:scopedEntries.filter(row=>!row.read).length
    readonly property var entries:scopedEntries.filter(row=>filter===0 || filter===1&&row.category===1 || filter===2&&!row.read || filter===3&&row.read)
    spacing: 12
    RowLayout {
        Layout.fillWidth: true
        Repeater {
            model: ["全部", "需关注", "未读", "已读"]
            delegate: Design.WorkbenchTab {
                required property int index
                required property string modelData
                checked: root.filter === index
                text: Design.UiText.get(modelData)
                onClicked: root.filter = index
                Accessible.name: text
            }
        }
        Item { Layout.fillWidth:true }
    }
    ListView {
        id: list
        Layout.fillWidth:true; Layout.fillHeight:true
        model:root.entries; clip:true; reuseItems:true; spacing:12
        ScrollBar.vertical:ScrollBar {}
        Label {anchors.centerIn:parent;visible:!list.count;text:Design.UiText.get("暂无符合条件的通知");color:Design.Theme.secondary}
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
                Accessible.onPressAction:root.visit(row.modelData)
                activeFocusOnTab:true
                background:Rectangle {radius:6;color:notice.hovered||notice.visualFocus?Design.Theme.hover:"transparent"}
                contentItem:ColumnLayout {
                    spacing:4
                    Label {Layout.fillWidth:true;text:row.modelData.title;textFormat:Text.PlainText;wrapMode:Text.Wrap;font.weight:Font.Medium;color:Design.Theme.text}
                    Label {
                        Layout.fillWidth:true;textFormat:Text.PlainText;elide:Text.ElideRight;font.pixelSize:12;color:Design.Theme.secondary
                        // 会话名与通知标题相同时省去重复摘要，保留原数据与跳转身份。
                        visible: text.trim() !== String(row.modelData.title || "").trim()
                        text:root.sessionRows.find(s=>s.session===row.modelData.session)?.title || Design.UiText.get(row.modelData.terminal?"工作区终端":"原会话当前不可用")
                    }
                    Label {font.pixelSize:12;color:Design.Theme.secondary;text:Qt.formatDateTime(new Date(row.modelData.time),"MM-dd hh:mm")+" · "+Design.UiText.get(["","需要关注","已完成","执行失败","已停止","结果待核对"][row.modelData.category]||"活动")}
                }
                onClicked:root.visit(row.modelData)
            }
            Design.IconButton {
                iconName:row.modelData.read?"bell":"check";enabled:root.writable
                tooltip:Design.UiText.get(row.modelData.read?"标为未读":"标为已读")
                onClicked:root.center.mark(row.modelData.id,!row.modelData.read)
            }
        }
    }
}
