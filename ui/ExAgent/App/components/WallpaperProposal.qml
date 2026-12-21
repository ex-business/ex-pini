pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
import "WallpaperIntent.js" as Intent

ColumnLayout {
    id: card
    required property var plan
    required property string identity
    signal finished(bool applied)
    readonly property bool chat: plan?.scope === 1
    readonly property var options: chat ? WallpaperStore.chat : WallpaperStore.home
    property int revision: -1
    property bool applied: false
    property bool cancelled: false
    readonly property bool stale: revision !== options.revision
    function reset() {
        applied = false
        cancelled = false
        revision = options.revision
    }
    Component.onCompleted: reset()
    onIdentityChanged: Qt.callLater(reset)
    onPlanChanged: Qt.callLater(reset)
    spacing: 8
    Design.InterfaceLabel {
        Layout.fillWidth: true
        text: Design.UiText.get(card.chat ? "聊天" : "首页") + " · " + Design.UiText.get(
            card.applied ? "已应用" : card.cancelled ? "已取消" : card.stale ? "设置已变化，请重新预览" : "本机外观预览")
        color: Design.Theme.secondary
    }
    Rectangle {
        visible: !!card.plan && !card.applied && !card.cancelled && !card.stale
        Layout.fillWidth: true
        Layout.preferredHeight: 92
        color: Design.Theme.background
        Design.WallpaperSurface {
            anchors.fill: parent
            chat: card.chat
            options: Object.assign({},card.options,card.plan?.patch || {})
        }
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        text: {
            const p = card.plan?.patch || {}
            const tr = key => Design.UiText.get(key)
            return Object.keys(p).map(k => tr(Intent.names[k]) + " " +
                (card.applied || card.cancelled || card.stale ? "" : Intent.value(k,card.options[k],tr)+" → ")+Intent.value(k,p[k],tr)).join("   ·   ")
        }
    }
    Design.InterfaceLabel {
        visible: !!WallpaperStore.error
        text: Design.UiText.error(WallpaperStore.error)
        color: Design.Theme.warning
        Layout.fillWidth: true
        wrapMode: Text.Wrap
    }
    RowLayout {
        visible: !card.applied && !card.cancelled
        Item { Layout.fillWidth: true }
        Design.DialogAction {
            text: Design.UiText.get("取消")
            onClicked: { card.cancelled = true; card.finished(false) }
        }
        Design.DialogAction {
            primary: true
            text: Design.UiText.get(card.stale ? "重新预览" : "确认应用")
            onClicked: {
                if (card.stale) { card.reset(); return }
                if (card.plan && WallpaperStore.configure(card.chat,card.plan.patch,card.revision)) {
                    card.applied = true
                    card.finished(true)
                }
            }
        }
    }
}
