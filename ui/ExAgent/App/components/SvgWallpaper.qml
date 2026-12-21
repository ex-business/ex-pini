pragma ComponentBehavior: Bound
import QtQuick
import QtWebEngine

// SVG 始终放在隔离的图片元素内。文档中只有固定 HTML 和经过校验的 Base64。
WebEngineView {
    id: wallpaper
    required property string imageData
    required property bool playing
    backgroundColor: "transparent"
    enabled: false
    focus: false
    activeFocusOnTab: false
    profile: WebEngineProfile { offTheRecord: true }
    settings.javascriptEnabled: false
    settings.dnsPrefetchEnabled: false
    settings.hyperlinkAuditingEnabled: false
    settings.localContentCanAccessRemoteUrls: false
    settings.localContentCanAccessFileUrls: false
    settings.pluginsEnabled: false
    settings.pdfViewerEnabled: false
    settings.fullScreenSupportEnabled: false
    settings.screenCaptureEnabled: false
    settings.focusOnNavigationEnabled: false
    onNewWindowRequested: request => {}
    onPermissionRequested: permission => permission.deny()
    onContextMenuRequested: request => request.accepted = true
    onNavigationRequested: request => {
        if (request.url.toString() !== "about:blank" && !request.url.toString().startsWith("data:text/html"))
            request.reject()
    }
    function render() {
        if (!imageData || !imageData.startsWith("data:image/svg+xml;base64,")) return
        let source = imageData
        // 暂停时移除动画定义，保留图层样式和静态首帧。
        if (!playing) {
            const bytes = Qt.atob(source.split(",")[1])
            source = "data:image/svg+xml;base64," + Qt.btoa(bytes.replace(/@(?:-webkit-)?keyframes/gi, "@pini-paused"))
        }
        loadHtml("<!doctype html><meta http-equiv='Content-Security-Policy' content=\"default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'\"><style>body{margin:0;overflow:hidden}img{width:100vw;height:100vh;object-fit:cover}</style><img src='" + source + "'>")
    }
    Component.onCompleted: Qt.callLater(render)
    onPlayingChanged: Qt.callLater(render)
    onImageDataChanged: Qt.callLater(render)
}
