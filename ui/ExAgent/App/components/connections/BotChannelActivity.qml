pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Design.WorkbenchDialog {
    id: panel
    required property var service
    property var channel: ({})
    property var rows: []
    property string cursor: ""
    property var previous: []
    property string nextPage: ""
    property string failure: ""
    property bool listening: false
    readonly property bool revoked: channel.state === 2
    signal channelChangedByUser()
    title: Design.UiText.get("渠道活动")
    modal: true
    anchors.centerIn: Overlay.overlay
    preferredHeight: 444
    width: Math.min(640, Overlay.overlay ? Overlay.overlay.width - 32 : 640)

    function begin(item) {
        channel = item
        rows = []
        previous = []
        cursor = nextPage = failure = ""
        reload("")
        open()
    }
    function reload(after) {
        const result = service.operate("channel-activity", { channel: channel.id, limit: 20, after: after })
        if (!result.ok) { failure = Design.UiText.error(result.error); return false }
        failure = ""
        channel = result.result.channel
        listening = result.result.listening === 1
        // 未变化时保留委托和键盘焦点，避免定时刷新中断点击。
        if (JSON.stringify(rows) !== JSON.stringify(result.result.items)) rows = result.result.items
        nextPage = result.result.next || ""
        if (cursor !== after) events.positionViewAtBeginning()
        cursor = after
        return true
    }
    function delivery(item) {
        if (item.delivery === 2) return Design.UiText.get("回复已送达")
        if (revoked) return Design.UiText.get("已撤权")
        if (channel.state === 0) return Design.UiText.get("已停用")
        return Design.UiText.get([item.state < 3 ? "等待结果" : "等待回复", "回复中", "回复已送达", "等待重试", "回复已停止"][item.delivery])
    }
    // 只在用户查看首页时刷新，避免翻页和二次确认时替换所选事件。
    Timer {
        interval: 4000; repeat: true
        running: panel.visible && !confirm.visible && !panel.cursor && !panel.failure && !events.moving && events.atYBeginning
        onTriggered: panel.reload("")
    }
    Design.WorkbenchConfirmDialog {
        id: confirm
        parent: Overlay.overlay
        property string eventId: ""
        title: Design.UiText.get(eventId ? "重发回复" : "撤销授权")
        destructive: !eventId
        primaryText: title
        message: Design.UiText.get(eventId ? "仅重发已有结果，不重新执行任务。" : "撤权不可恢复。历史记录仍占用 32 个渠道名额中的一个。已发出的请求无法撤回，运行中的任务会继续。")
        onPrimaryRequested: {
            const result = eventId ? panel.service.operate("channel-retry", { event: eventId })
                                   : panel.service.operate("channel-revoke", { channel: panel.channel.id })
            if (!result.ok) { detail = Design.UiText.error(result.error); return }
            accept()
            panel.reload(panel.cursor)
            panel.channelChangedByUser()
        }
    }
    contentItem: ColumnLayout {
        spacing: 10
        RowLayout {
            Layout.fillWidth: true
            Design.InterfaceLabel {
                Layout.fillWidth: true; Layout.minimumWidth: 0
                textFormat: Text.PlainText; elide: Text.ElideMiddle; font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium
                text: (panel.channel.name || "") + "  ·  " + (panel.channel.identity || "")
            }
            Design.InterfaceLabel {
                text: Design.UiText.get(panel.revoked ? "已撤权" : panel.channel.state !== 1 ? "已停用"
                      : panel.listening ? "已启用 · 正在监听" : "已启用 · 未监听")
                color: panel.listening && panel.channel.state === 1 ? Design.Theme.accent : Design.Theme.secondary
            }
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Design.Theme.captionSize; textFormat: Text.PlainText
            color: panel.failure ? Design.Theme.danger : Design.Theme.secondary
            text: panel.failure || Design.UiText.get(panel.revoked ? "仅保留历史记录，新消息与未发出的回复均已停止。" : "仅在 Pini 运行时处理。退出后需重新启动监听。")
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.divider }
        ListView {
            id: events
            Layout.fillWidth: true; Layout.fillHeight: true; clip: true
            model: panel.rows
            ScrollBar.vertical: ScrollBar {}
            Design.InterfaceLabel {
                anchors.centerIn: parent; visible: !events.count && !panel.failure
                color: Design.Theme.secondary; text: Design.UiText.get("暂无渠道消息")
            }
            delegate: Item {
                id: entry
                required property var modelData
                width: events.width; height: 74
                RowLayout {
                    anchors.fill: parent; anchors.rightMargin: 8; spacing: 8
                    ColumnLayout {
                        Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 4
                        Design.InterfaceLabel {
                            Layout.fillWidth: true; Layout.minimumWidth: 0
                            text: entry.modelData.event; elide: Text.ElideMiddle; textFormat: Text.PlainText
                            font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium
                        }
                        Design.InterfaceLabel {
                            text: Design.UiText.get(panel.revoked && entry.modelData.state === 0 ? "已停止派发" :
                                  ["排队中", "派发中", "执行中", "已完成", "执行失败", "待核对"][entry.modelData.state])
                            color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize
                        }
                    }
                    Design.InterfaceLabel {
                        Layout.preferredWidth: Math.min(190, entry.width * 0.38)
                        text: panel.delivery(entry.modelData) + (entry.modelData.attempt ? " · " + Design.UiText.get("%1 次").replace("%1", entry.modelData.attempt) : "")
                        wrapMode: Text.Wrap
                        color: entry.modelData.delivery === 4 && !panel.revoked ? Design.Theme.warning : Design.Theme.secondary
                    }
                    Item {
                        implicitWidth: Math.min(106, resend.implicitWidth); implicitHeight: 36
                        Design.DialogAction {
                            id: resend
                            visible: entry.modelData.delivery === 4 && panel.channel.state === 1
                            quiet: true; text: Design.UiText.get("重发回复")
                            onClicked: {
                                confirm.detail = ""
                                confirm.eventId = entry.modelData.id
                                confirm.contextText = entry.modelData.event
                                confirm.open()
                            }
                        }
                    }
                }
                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Design.Theme.divider }
            }
        }
    }
    footer: RowLayout {
        Design.DialogAction {
            Layout.leftMargin: 16; Layout.bottomMargin: 12
            visible: !panel.revoked && !!panel.channel.id; destructive: true; quiet: true
            text: Design.UiText.get("撤销授权")
            onClicked: {
                confirm.detail = ""
                confirm.eventId = ""
                confirm.contextText = panel.channel.name + " · " + panel.channel.identity
                confirm.open()
            }
        }
        Item { Layout.fillWidth: true }
        Design.IconButton {
            Layout.bottomMargin: 12
            visible: !!panel.previous.length || !!panel.nextPage
            enabled: !!panel.previous.length
            iconName: "back"; tooltip: Design.UiText.get("上一页")
            onClicked: if (panel.reload(panel.previous[panel.previous.length-1])) panel.previous = panel.previous.slice(0,-1)
        }
        Design.IconButton {
            Layout.bottomMargin: 12
            visible: !!panel.previous.length || !!panel.nextPage
            enabled: !!panel.nextPage
            iconName: "right"; tooltip: Design.UiText.get("下一页")
            onClicked: {
                const old = panel.cursor
                if (panel.reload(panel.nextPage)) panel.previous = panel.previous.concat([old])
            }
        }
        Design.DialogAction { Layout.bottomMargin: 12; quiet: true; text: Design.UiText.get("刷新"); onClicked: panel.reload(panel.cursor) }
        Design.DialogAction { Layout.bottomMargin: 12; Layout.rightMargin: 20; primary: true; text: Design.UiText.get("关闭"); onClicked: panel.close() }
    }
}
