pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
WorkbenchDialog {
        id: setup;
        property LanguageDocument service
        signal connected()
        onServiceChanged: close()
        function begin() { if (!service) return; serverPath.text = service.configuration.program || ""; serverArgs.text = service.configuration.arguments || ""; remoteHost.text=service.configuration.host || ""; remoteFolder.text=service.configuration.remoteRoot || ""; open() }
        parent: Overlay.overlay; anchors.centerIn: parent; title: Design.UiText.get("语言服务设置")
        modal: true; standardButtons: Dialog.NoButton
        contentItem: ScrollView {
            clip: true; contentWidth: availableWidth
            implicitHeight: Math.min(body.implicitHeight,setup.maximumBodyHeight)
            ColumnLayout {
            id: body
            width: parent.width
            spacing: 12
            Design.InterfaceLabel { textFormat: Text.PlainText; Layout.fillWidth: true; text: setup.service ? ({go:"Go",cpp:"C++",c:"C",python:"Python",rust:"Rust",mod:"Go Module",javascript:"JavaScript",typescript:"TypeScript"}[setup.service.language] || setup.service.language) : ""; color: Design.Theme.secondary }
            Design.InterfaceLabel { textFormat: Text.PlainText; Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("使用本机 stdio LSP 服务器；点击连接后启动，配置可复用。") }
            DialogInput { id:remoteHost;Layout.fillWidth:true;placeholderText:Design.UiText.get("SSH主机别名（留空使用本机）");maximumLength:128 }
            DialogInput { id:remoteFolder;Layout.fillWidth:true;visible:!!remoteHost.text;placeholderText:Design.UiText.get("远程工作区绝对路径");maximumLength:4096 }
            Design.InterfaceLabel {visible:!!remoteHost.text;Layout.fillWidth:true;wrapMode:Text.Wrap;text:Design.UiText.get("使用已配对SSH主机；远程目录须与本地工作区对应，文件同步由SSH工作区管理。");color:Design.Theme.secondary}
            DialogAction {
                text: Design.UiText.get("检测已安装服务")
                enabled: !!setup.service
                onClicked: { const found = setup.service.detectServer(); serverPath.text = found.program || ""; serverArgs.text = found.arguments || "" }
            }
            Design.InterfaceLabel { visible: !serverPath.text.trim(); Layout.fillWidth: true; wrapMode: Text.Wrap; text: Design.UiText.get("未检测到可用服务，请安装对应语言服务器或指定可执行文件。"); color: Design.Theme.secondary }
            DialogInput { id: serverPath; Layout.fillWidth: true; placeholderText: Design.UiText.get("服务器可执行文件绝对路径") }
            ScrollView {
                Layout.fillWidth: true; Layout.preferredHeight: 86
                TextArea { id: serverArgs; placeholderText: Design.UiText.get("启动参数，每项一行"); textFormat: TextEdit.PlainText; selectByMouse: true; color: Design.Theme.text; background: Rectangle { radius: Design.Theme.controlRadius; color: Design.Theme.surface; border.color: Design.Theme.border } }
            }
            Design.InterfaceLabel { textFormat: Text.PlainText; Layout.fillWidth: true; visible: !!setup.service && !!setup.service.message; text: setup.service ? Design.UiText.get(setup.service.message) : ""; wrapMode: Text.Wrap; color: Design.Theme.warning }

            }
        }
        footer: WorkbenchDialogActions {
                secondaryText: setup.service && setup.service.state !== 0 ? Design.UiText.get("断开") : ""
                primaryText: Design.UiText.get("连接")
                primaryEnabled: !!serverPath.text.trim()
                onSecondaryRequested: if (setup.service) setup.service.disconnectServer()
                onCancelled: setup.close()
                onPrimaryRequested: { if (setup.service) { setup.service.connectServer(serverPath.text,serverArgs.text,remoteHost.text,remoteFolder.text); if (!setup.service.message && (setup.service.state===1 || setup.service.state===2)) { setup.close(); setup.connected() } } }
            }
    }
