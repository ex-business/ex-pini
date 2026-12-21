pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

Design.WorkbenchDialog {
    id: panel
    required property var controller
    readonly property var nodes: controller.lanNodes
    readonly property var info: nodes ? nodes.status : ({})
    signal collaborationRequested()
    readonly property bool pluginEnabled: info.enabled===1
    property int section: 0
    property string invitation: ""
    property string localError: ""
    title: Design.UiText.get("局域网节点")
    sizeClass: WorkbenchDialog.Wide
    anchors.centerIn: Overlay.overlay
    modal: true
    function api(action, params) {
        const reply=nodes.operate(action,params || {})
        localError=reply.error || ""
        return reply.ok ? reply.result : null
    }
    function name(id) { const p=(nodes.peers || []).find(p => p.id===id);return p?p.name:id.slice(0,8) }
    contentItem: ScrollView {
        id: body
        contentWidth: availableWidth; clip: true
        implicitHeight: Math.min(form.implicitHeight,panel.maximumBodyHeight)
        ColumnLayout {
            id: form; width: body.availableWidth; spacing: 12
            Label { visible: !panel.pluginEnabled; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("局域网节点插件已停用，请先在插件管理中启用。"); color: Design.Theme.secondary }
            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.secondary; text: Design.UiText.get("每个 Pini 都可托管服务并加入其他节点。连接需配对批准；项目与执行权限仍在各节点单独授权。") }
            Design.SelectableText { Layout.fillWidth: true; text: Design.UiText.get("本节点")+" · "+(panel.info.node || ""); textFormat: TextEdit.PlainText; wrapMode: TextEdit.Wrap; color: Design.Theme.secondary }
            Flow { Layout.fillWidth: true; spacing: 6
                Repeater { model: ["托管服务","加入节点","连接与消息"]
                    delegate: Design.DialogAction { required property int index; required property string modelData; text: Design.UiText.get(modelData); primary: panel.section===index; onClicked: panel.section=index }
                }
            }
            ColumnLayout { visible: panel.section===0; Layout.fillWidth: true; spacing: 10
                Label { text: Design.UiText.get(["已停止","准备 TLS 身份","正在托管","启动失败"][panel.info.state || 0]); color: Design.Theme.text }
                Design.DialogInput { id: nodeName; Layout.fillWidth: true; text: panel.info.name || ""; placeholderText: Design.UiText.get("节点名称"); maximumLength: 80 }
                Label { text: Design.UiText.get("监听地址"); color: Design.Theme.secondary }
                Design.DialogSelect { id: address; Layout.fillWidth: true; model: panel.info.addresses || [] }
                Design.DialogInput { id: port; Layout.fillWidth: true; text: "8766"; placeholderText: Design.UiText.get("端口"); inputMethodHints: Qt.ImhDigitsOnly }
                Flow { Layout.fillWidth: true; spacing: 6
                    Design.DialogAction { text: Design.UiText.get("启动节点服务"); primary: true; enabled: panel.pluginEnabled && panel.info.writable===1 && [0,3].includes(panel.info.state); onClicked: panel.api("start",{address:address.currentText,port:Number(port.text),name:nodeName.text}) }
                    Design.DialogAction { text: Design.UiText.get("停止节点服务"); enabled: panel.pluginEnabled && [1,2].includes(panel.info.state); onClicked: { panel.api("stop");panel.invitation="" } }
                    Design.DialogAction { text: Design.UiText.get("生成节点邀请"); enabled: panel.pluginEnabled && panel.info.state===2; onClicked: { const r=panel.api("offer");if(r)panel.invitation=r.invitation } }
                }
                Design.SelectableText { Layout.fillWidth: true; textFormat: TextEdit.PlainText; wrapMode: TextEdit.Wrap; text: panel.info.origin || ""; color: Design.Theme.secondary }
                Design.SelectableText { Layout.fillWidth: true; visible: !!panel.info.fingerprint; textFormat: TextEdit.PlainText; wrapMode: TextEdit.Wrap; text: Design.UiText.get("证书指纹")+" · "+(panel.info.fingerprint || ""); color: Design.Theme.secondary }
                Label { Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("TLS 身份自动生成并保存在本节点。邀请含一次性凭据，5 分钟有效，请通过可信渠道交给对方。停止服务不删除连接与消息。"); color: Design.Theme.secondary }
                ScrollView { visible: !!panel.invitation; Layout.fillWidth: true; Layout.preferredHeight: 100; clip: true
                    TextArea { text: panel.invitation; readOnly: true; selectByMouse: true; textFormat: TextEdit.PlainText; wrapMode: TextEdit.Wrap; color: Design.Theme.text; background: Rectangle { color: panel.palette.base; radius: Design.Theme.controlRadius } }
                }
            }
            ColumnLayout { visible: panel.section===1; Layout.fillWidth: true; spacing: 10
                Design.DialogAction { enabled: panel.pluginEnabled; text: Design.UiText.get("发现局域网节点"); onClicked: panel.api("discover") }
                Label { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.secondary; text: Design.UiText.get("发现结果仅作地址提示，不会自动信任。向托管端索取完整邀请，核对节点身份和指纹后加入。") }
                Repeater { model: panel.nodes ? panel.nodes.discovered : []
                    delegate: Label { required property var modelData; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; text: modelData.name+" · "+modelData.origin; color: Design.Theme.secondary }
                }
                Design.DialogTextArea { id: joinText; Layout.fillWidth: true; placeholderText: Design.UiText.get("粘贴完整节点邀请") }
                Design.DialogAction { text: Design.UiText.get("申请加入节点"); primary: true; enabled: panel.pluginEnabled && panel.info.writable===1 && !!joinText.text.trim(); onClicked: { if(panel.api("join",{invitation:joinText.text})){joinText.text="";panel.section=2} } }
            }
            ColumnLayout { visible: panel.section===2; Layout.fillWidth: true; spacing: 10
                Label { visible: !panel.nodes || panel.nodes.peers.length===0; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("尚无节点连接。托管服务并生成邀请，或加入另一节点。"); color: Design.Theme.secondary }
                Design.DialogAction { text: Design.UiText.get("管理任务协作"); enabled: !!panel.controller.networkWorkers; onClicked: {panel.close();panel.collaborationRequested()} }
                ListView { Layout.fillWidth: true; Layout.preferredHeight: Math.min(contentHeight,240); clip: true; reuseItems: true; spacing: 10; model: panel.nodes ? panel.nodes.peers : []
                    delegate: ColumnLayout {
                        id: connection; required property var modelData; width: ListView.view.width; spacing: 6
                        Label { Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; text: connection.modelData.name+" · "+Design.UiText.get(["待批准","已批准","已撤销"][connection.modelData.state])+" · "+Design.UiText.get(connection.modelData.online===1?"在线":"离线"); color: Design.Theme.text }
                        Label { visible: !!connection.modelData.lastError; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; text: Design.UiText.get(connection.modelData.lastError || ""); color: panel.warningBorder }
                        Design.SelectableText { Layout.fillWidth: true; textFormat: TextEdit.PlainText; wrapMode: TextEdit.Wrap; text: connection.modelData.node; color: Design.Theme.secondary }
                        Flow { Layout.fillWidth: true; spacing: 6
                            Design.DialogAction { enabled: panel.pluginEnabled; visible: connection.modelData.direction===1 && connection.modelData.state===0; text: Design.UiText.get("批准加入"); primary: true; onClicked: panel.api("approve",{peer:connection.modelData.id,state:1}) }
                            Design.DialogAction { enabled: panel.pluginEnabled; visible: connection.modelData.direction===1 && connection.modelData.state!==2; text: Design.UiText.get("撤销连接"); onClicked: panel.api("approve",{peer:connection.modelData.id,state:2}) }
                            Design.DialogAction { enabled: panel.pluginEnabled; visible: connection.modelData.direction===2 && connection.modelData.state!==2; text: Design.UiText.get("检查连接"); onClicked: panel.api("retry",{peer:connection.modelData.id}) }
                            Design.DialogAction { enabled: panel.pluginEnabled; visible: connection.modelData.direction===2 && connection.modelData.state!==2; text: Design.UiText.get("离开节点"); onClicked: panel.api("leave",{peer:connection.modelData.id}) }
                            Design.DialogAction { enabled: panel.pluginEnabled; visible: connection.modelData.direction===2 && connection.modelData.state===1; text: Design.UiText.get("用于任务协作"); onClicked: { const r=panel.controller.networkWorkers.operate("addLanHost",{connection:connection.modelData.id});panel.localError=r.error || "" } }
                        }
                        Repeater { model: connection.modelData.direction===1 && connection.modelData.state===1 && panel.controller.networkWorkers ? panel.controller.networkWorkers.workers.filter(w => w.peer===connection.modelData.node && w.enabled===1) : []
                            delegate: Design.DialogCheckBox { enabled: panel.pluginEnabled; required property var modelData; Layout.fillWidth: true; text: Design.UiText.get("允许当前连接使用 Worker")+" · "+modelData.label; checked: (connection.modelData.workers || []).includes(modelData.id); onToggled: panel.api("worker-grant",{peer:connection.modelData.id,worker:modelData.id,state:checked?1:0}) }
                        }
                        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Design.Theme.border }
                    }
                }
                Label { text: Design.UiText.get("发送到节点"); color: Design.Theme.secondary }
                Design.DialogSelect { id: recipient; Layout.fillWidth: true; model: panel.nodes ? panel.nodes.peers.filter(p => p.state===1) : []; textRole: "name"; valueRole: "id" }
                Design.DialogInput { id: message; Layout.fillWidth: true; maximumLength: 8192; placeholderText: Design.UiText.get("节点消息") }
                Design.DialogAction { text: Design.UiText.get("发送节点消息"); enabled: panel.pluginEnabled && !!recipient.currentValue && !!message.text.trim(); onClicked: { if(panel.api("send",{peer:recipient.currentValue,text:message.text}))message.clear() } }
                ListView { Layout.fillWidth: true; Layout.preferredHeight: 180; clip: true; reuseItems: true; spacing: 8; model: panel.nodes ? panel.nodes.messages.slice().reverse() : []
                    delegate: ColumnLayout { id: row; required property var modelData; width: ListView.view.width
                        Label { Layout.fillWidth: true; textFormat: Text.PlainText; wrapMode: Text.Wrap; text: panel.name(row.modelData.peer)+" · "+Design.UiText.get(row.modelData.direction===1?"收到":row.modelData.state===1?"已送达":"待发送"); color: Design.Theme.secondary }
                        Design.SelectableText { Layout.fillWidth: true; text: row.modelData.text; textFormat: TextEdit.PlainText; wrapMode: TextEdit.Wrap; color: Design.Theme.text }
                    }
                }
            }
            Label { visible: !!panel.localError || (!!panel.nodes && !!panel.nodes.error); Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; text: Design.UiText.get(panel.localError || (panel.nodes ? panel.nodes.error : "")); color: panel.warningBorder }
        }
    }
    footer: Design.WorkbenchDialogActions { primaryText: Design.UiText.get("完成"); onPrimaryRequested: panel.close(); onCancelled: panel.close() }
}
