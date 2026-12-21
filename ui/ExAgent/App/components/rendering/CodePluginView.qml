pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtWebEngine
import QtWebChannel
import ExAgent.App as Design
Design.WorkbenchDialog {
    id: root
    property var session: null
    property string pluginName
    property string errorText
    property var panels: []
    property var selectPanel
    title: Design.UiText.get("插件面板") + " · " + pluginName
    anchors.centerIn: Overlay.overlay
    sizeClass: Design.WorkbenchDialog.Wide
    modal: false
    standardButtons: Dialog.Close
    function replaceSession(value) {
        if (!value) return
        if(session && session!==value) { browser.active=false;const old=session;session=null;Qt.callLater(()=>old.release()) }
        session=value;browser.active=true
    }
    function begin(value, name, items, factory) {
        panels=items||[];selectPanel=factory;panelChoice.currentIndex=0
        replaceSession(value);pluginName=name;errorText="";open()
    }
    onClosed: { browser.active=false; const old=session; session=null; if(old) Qt.callLater(()=>old.release()) }
    Connections { target: root.session; function onRevoked() { root.close() } }
    contentItem: ColumnLayout {
        spacing: 8
        Design.DialogSelect {
            id: panelChoice
            Layout.fillWidth: true
            visible: root.panels.length > 1
            model: root.panels
            textRole: "title"
            onActivated: if (root.selectPanel) root.replaceSession(root.selectPanel(root.panels[currentIndex].id))
        }
        Label { Layout.fillWidth: true; text: Design.UiText.get("隔离插件页面 · 仅能调用已授权的插件命令"); color: Design.Theme.secondary; wrapMode: Text.Wrap }
        Label { visible: !!root.errorText; Layout.fillWidth: true; textFormat: Text.PlainText; text: root.errorText; color: Design.Theme.danger; wrapMode: Text.Wrap }
        Loader {
            id: browser
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(540, root.maximumBodyHeight - 50)
            active: false
            sourceComponent: Component {
                WebEngineView {
                    id: page
                    objectName: "isolatedPluginPage"
                    profile: root.session.profile
                    url: root.session.url
                    backgroundColor: Design.Theme.background
                    property int missedPings: 0
                    settings.javascriptEnabled: true
                    settings.unknownUrlSchemePolicy: WebEngineSettings.DisallowUnknownUrlSchemes
                    settings.javascriptCanAccessClipboard: false
                    settings.javascriptCanPaste: false
                    settings.localStorageEnabled: false
                    settings.dnsPrefetchEnabled: false
                    settings.hyperlinkAuditingEnabled: false
                    settings.localContentCanAccessRemoteUrls: false
                    settings.localContentCanAccessFileUrls: false
                    settings.pluginsEnabled: false
                    settings.pdfViewerEnabled: false
                    settings.fullScreenSupportEnabled: false
                    settings.screenCaptureEnabled: false
                    settings.webGLEnabled: false
                    settings.navigateOnDropEnabled: false
                    webChannel: WebChannel {
                        Component.onCompleted: if (root.session) registerObject("exPlugin", root.session.bridge)
                    }
                    userScripts.collection: [{
                        name: "ex-code-plugin-bridge",
                        injectionPoint: WebEngineScript.DocumentCreation,
                        worldId: WebEngineScript.MainWorld,
                        runsOnSubFrames: false,
                        sourceCode: root.session ? root.session.bootstrap : ""
                    }]
                    onRenderProcessPidChanged: if(root.session) root.session.renderer(page.renderProcessPid)
                    onNavigationRequested: request => { if(!root.session || !root.session.permits(request.url)) request.reject() }
                    onNewWindowRequested: request => {}
                    onFileDialogRequested: request => { request.accepted=true; request.dialogReject() }
                    onJavaScriptDialogRequested: request => { request.accepted=true; request.dialogReject() }
                    onContextMenuRequested: request => request.accepted=true
                    onPermissionRequested: permission => permission.deny()
                    onRenderProcessTerminated: (status, code) => { root.errorText=Design.UiText.get("插件页面已退出"); browser.active=false }
                    Timer {
                        interval: 1000; running: root.visible; repeat: true
                        onTriggered: {
                            if(++page.missedPings>5) { root.errorText=Design.UiText.get("插件页面无响应，已关闭"); browser.active=false; return }
                            page.runJavaScript("1", value=>{ if(value===1) page.missedPings=0 })
                        }
                    }
                }
            }
        }
    }
}
