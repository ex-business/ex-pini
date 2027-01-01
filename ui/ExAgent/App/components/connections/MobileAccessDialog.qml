pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

Design.WorkbenchDialog {
    id: root
    objectName: "mobileAccess"
    required property QtObject controller
    title: sharingMode ? "共享 Agent" : "移动接入"
    property bool sharingMode: false
    property var leaseInfo: ({})
    anchors.centerIn: Overlay.overlay; modal: true; sizeClass: Design.WorkbenchDialog.Wide; standardButtons: Dialog.Close
    property string errorText
    property string origin
    property string offerUrl
    property string sessionId
    property string sessionTitle
    property var devices: []
    function syncAppearance() { if (controller.mobile) controller.mobile.setAppearance(Design.Theme.tokens, Design.UiText.catalog, AppearanceRegistry.language) }
    Component.onCompleted: syncAppearance()
    Connections { target: Design.Theme; function onTokensChanged() { root.syncAppearance() } }
    Connections { target: Design.UiText; function onCatalogChanged() { root.syncAppearance() } }
    function api(action, params) {
        const value = controller.mobile.operate(action, params || {})
        if (!value.ok) errorText = value.error
        return value.ok ? value.result : null
    }
    function refresh() {
        const status = api("status"), list = api("devices")
        if (status) origin = status.origin || ""
        if (list) { const rows = list.items.filter(d => !root.sharingMode || (d.sharing === 1 && d.session === root.sessionId)); if (JSON.stringify(devices) !== JSON.stringify(rows)) devices = rows }
        if (root.sharingMode && root.sessionId) { const lease = api("sharing.status", {session: root.sessionId}); if (lease) leaseInfo = lease }
        if (lifecycle.item) lifecycle.item.refresh()
    }
    function begin(shared = false) { lifecycle.active = false; sharingMode = shared; lifecycle.active = shared; scope.currentIndex = 0; peer.text = ""; sessionId = controller.currentSessionId; sessionTitle = controller.sessionTitle; errorText = ""; offerUrl = ""; refresh(); open() }
    Timer { interval: 1500; repeat: true; running: root.visible; onTriggered: root.refresh() }
    contentItem: ScrollView {
        implicitHeight: Math.min(root.maximumBodyHeight, form.implicitHeight, 520)
        contentWidth: availableWidth; clip: true
        ColumnLayout {
            id: form; width: root.availableWidth; spacing: 12
            Label { text: Design.UiText.get(root.sharingMode ? "共享当前 Agent：受邀者可阅读此会话历史，发送需由你明确交接。Agent 继续使用本会话现有文件和网络权限；这不是文件权限隔离。60 秒失联自动交还，桌面可随时收回。" : "手机仅访问你授权的单个会话，桌面继续持有执行与权限。"); Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.secondary }
            RowLayout {
                Layout.fillWidth: true
                Design.DialogInput { id: address; Layout.fillWidth: true; text: "127.0.0.1"; placeholderText: Design.UiText.get("本机 IPv4 地址") }
                Design.DialogInput { id: port; Layout.preferredWidth: 100; text: "8765"; inputMethodHints: Qt.ImhDigitsOnly; placeholderText: Design.UiText.get("端口") }
            }
            Design.DialogInput { id: certificate; Layout.fillWidth: true; placeholderText: Design.UiText.get("TLS 证书 PEM 绝对路径（本机预览可留空）") }
            Design.DialogInput { id: key; Layout.fillWidth: true; placeholderText: Design.UiText.get("TLS 私钥 PEM 绝对路径，仅本人可读写") }
            Label { text: Design.UiText.get("127.0.0.1 仅供本机浏览器预览。手机访问需填写局域网地址及浏览器信任的 TLS 证书。"); Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.secondary }
            RowLayout {
                Design.DialogAction {
                    text: Design.UiText.get(root.origin ? "重新启动接入" : "启动接入"); primary: true
                    onClicked: { root.errorText = ""; root.offerUrl = ""; if (root.api("start", {address: address.text, port: Number(port.text), certificate: certificate.text, key: key.text})) root.refresh() }
                }
                Design.DialogAction { text: Design.UiText.get("停止接入"); enabled: !!root.origin; onClicked: { root.api("stop"); root.offerUrl = ""; root.refresh() } }
            }
            Label { text: root.origin; visible: !!text; textFormat: Text.PlainText; Layout.fillWidth: true; wrapMode: Text.Wrap }
            Label { text: Design.UiText.get("配对会话") + " · " + root.sessionTitle; textFormat: Text.PlainText; Layout.fillWidth: true; wrapMode: Text.Wrap; font.bold: true }
            // 邀请选择单设备或明确的第二台网关。原共享控制和只读邀请没有跨机入口。
            Design.DialogInput {
                id: peer
                Layout.fillWidth: true
                visible: !root.sharingMode && scope.currentIndex === 1
                placeholderText: Design.UiText.get("另一台电脑的接入地址，留空仅本机")
                onTextChanged: root.offerUrl = ""
            }
            Label {
                visible: !root.sharingMode && scope.currentIndex === 1
                text: Design.UiText.get("双机协作需在两台电脑上互填地址并分别配对。仅填写可信地址，不含配对码。手机可转交确认过的文字，不同步文件和权限。")
                Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.secondary
            }
            RowLayout {
                Layout.fillWidth: true
                Design.DialogSelect { id: scope; onCurrentIndexChanged: root.offerUrl = ""; Layout.fillWidth: true; model: [Design.UiText.get("只读查看"), Design.UiText.get("查看并发送消息")] }
                Design.DialogAction { text: Design.UiText.get("生成配对链接"); enabled: !!root.origin && !!root.sessionId; onClicked: { root.errorText = ""; const args = {session: root.sessionId, scope: scope.currentIndex + 1}
                    if (!root.sharingMode && scope.currentIndex === 1 && peer.text.trim()) args.peerOrigin = peer.text.trim()
                    const value = root.api(root.sharingMode ? "sharing.offer" : "offer", args); if (value) root.offerUrl = value.url } }
            }
            Design.SelectableText { Layout.fillWidth: true; visible: !!root.offerUrl; text: root.offerUrl; textFormat: TextEdit.PlainText; wrapMode: TextEdit.Wrap; color: Design.Theme.text }
            Label { visible: root.sharingMode && !!root.offerUrl; text: Design.UiText.get("共享授权 24 小时后过期。配对链接相当于邀请凭证，请通过可信渠道发送给受邀者。"); Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.secondary }
            Label { visible: !!root.offerUrl; text: Design.UiText.get("链接含一次性配对码，5 分钟内有效。只交给你要授权的设备。"); Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.secondary }
            Label { text: root.errorText; visible: !!text; textFormat: Text.PlainText; Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.danger }
            Label { visible: root.sharingMode; text: Design.UiText.get(root.leaseInfo.state === 1 ? "控制权已交接，桌面输入暂时锁定" : "桌面持有控制权"); color: Design.Theme.secondary; Layout.fillWidth: true; wrapMode: Text.Wrap }
            Design.DialogAction { visible: root.sharingMode; text: Design.UiText.get("收回控制权"); enabled: root.leaseInfo.state === 1; onClicked: { root.api("sharing.reclaim", {session: root.sessionId, epoch: root.leaseInfo.epoch, revision: root.leaseInfo.revision}); root.refresh() } }
            Repeater {
                model: root.devices
                delegate: RowLayout {
                    id: deviceRow
                    required property var modelData
                    Layout.fillWidth: true
                    Label { text: deviceRow.modelData.name + (deviceRow.modelData.peerOrigin ? " · " + deviceRow.modelData.peerOrigin : "") + " · " + Design.UiText.get(deviceRow.modelData.scope === 1 ? "只读" : "允许发送") + " · " + Design.UiText.get(deviceRow.modelData.state === 1 ? "已授权" : "已撤销"); textFormat: Text.PlainText; Layout.fillWidth: true; wrapMode: Text.Wrap }
                    Design.DialogAction { visible: root.sharingMode && deviceRow.modelData.scope === 2; text: Design.UiText.get(root.leaseInfo.requests && root.leaseInfo.requests.indexOf(deviceRow.modelData.id) >= 0 ? "同意交接" : "交接控制"); enabled: deviceRow.modelData.state === 1 && deviceRow.modelData.expires * 1000 > Date.now() && root.leaseInfo.owner !== deviceRow.modelData.id; onClicked: { root.api("sharing.grant", {session: root.sessionId, device: deviceRow.modelData.id, epoch: root.leaseInfo.epoch, revision: root.leaseInfo.revision}); root.refresh() } }
                    Design.DialogAction { text: Design.UiText.get("撤销授权"); enabled: deviceRow.modelData.state === 1; onClicked: { root.api(root.sharingMode ? "sharing.revoke" : "revoke", root.sharingMode ? {session: root.sessionId, device: deviceRow.modelData.id} : {id: deviceRow.modelData.id}); root.refresh() } }
                }
            }
            Loader {
                id: lifecycle; active: root.sharingMode; Layout.fillWidth: true
                sourceComponent: Design.SharingLifecycleSection {
                    gateway: root.controller.mobile; sessionId: root.sessionId; sessionTitle: root.sessionTitle; leaseInfo: root.leaseInfo
                    onFailure: reason => root.errorText = reason
                    onSharingClosed: { root.offerUrl = ""; root.refresh() }
                }
            }
        }
    }
}
