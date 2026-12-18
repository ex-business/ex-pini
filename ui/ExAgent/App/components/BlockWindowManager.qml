pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQml.Models
import ExAgent.Chat
import ExAgent.App as Design

Instantiator {
    id: manager
    required property ChatController controller
    required property Window hostWindow
    // 已打开的窗口和导出框都必须复核原来源，不从当前前台会话推断权限。
    function canRead(block) {
        if (!block.threadSession && !block.threadArtifact) return true
        const access = runtime?.employeeThreadAccess(block.threadSession || "", block.threadArtifact || "")
        return !!access && access.readable !== false
    }
    readonly property var runtime: controller.teamRuntime
    model: controller.blockViews.windowModel
    // 模型移除与原生窗口销毁并不同步。收回时直接关闭本代窗口，不等下一帧释放委托。
    onObjectRemoved: (index, object) => object.retireWindow()
    delegate: Window {
        id: blockWindow
        required property string blockId
        required property string viewId
        readonly property var snapshot: {
            const version = manager.controller.blockViews.revision
            return manager.controller.blockViews.snapshot(blockId)
        }
        readonly property bool mediaWindow: Number(snapshot.rendererKind) === 5 || Number(snapshot.rendererKind) === 6
        transientParent: manager.hostWindow
        property bool revoked: false
        property bool retired: false
        property bool readyToShow: false
        visible: readyToShow && !revoked && !retired
        Component.onCompleted: {
            checkSource()
            readyToShow = !revoked
        }
        function checkSource() {
            if (retired || revoked || manager.canRead(snapshot)) return
            revoked = true
            // 先隐藏内容，按窗口身份异步收回，不能影响相同内容的新窗口。
            manager.controller.blockViews.closeWindow(blockId, viewId)
            retireWindow()
        }
        function retireWindow() {
            if (retired) return
            retired = true
            // 睡眠恢复时原生窗口可能仍在显示，显式关闭以释放窗口，不能只清空内容。
            blockWindow.hide()
            blockWindow.close()
        }
        Timer {
            interval: 2000; repeat: true
            running: !blockWindow.retired && !blockWindow.revoked && (!!blockWindow.snapshot.threadSession || !!blockWindow.snapshot.threadArtifact)
            onTriggered: blockWindow.checkSource()
        }
        Connections {
            target: manager.controller.teamRuntime
            function onChanged() { blockWindow.checkSource() }
        }
        width: mediaWindow ? 1000 : 780; height: mediaWindow ? 760 : 720
        minimumWidth: mediaWindow ? 680 : 420; minimumHeight: mediaWindow ? 520 : 320
        x: manager.hostWindow.x + Math.max(0, (manager.hostWindow.width - width) / 2)
        y: manager.hostWindow.y + Math.max(32, (manager.hostWindow.height - height) / 2)
        function activateContent() {
            checkSource()
            if (!visible || revoked || retired) return
            blockWindow.raise(); blockWindow.requestActivate()
        }
        Connections {
            target: manager.controller.blockViews
            function onFocusRequested(id: string) {
                if (id !== blockWindow.blockId) return
                blockWindow.checkSource()
                if (blockWindow.revoked || blockWindow.retired) return
                blockWindow.show(); blockWindow.raise(); blockWindow.requestActivate()
            }
        }
        title: snapshot.title || Design.BlockRendererRegistry.labelFor(Number(snapshot.rendererKind || 0))
        color: Design.Theme.background
        onClosing: {
            if (retired) return
            retired = true
            manager.controller.blockViews.closeWindow(blockId, viewId)
        }
        Design.WindowEntrance {
            anchors.fill: parent
            ready: mediaLoader.status === Loader.Ready || contentLoader.status === Loader.Ready
            onReadyChanged: if (ready) Qt.callLater(blockWindow.activateContent)
        Loader {
            id: mediaLoader
            focus: true
            anchors.fill: parent
            active: Number(blockWindow.snapshot.rendererKind) === 5 || Number(blockWindow.snapshot.rendererKind) === 6
            sourceComponent: Design.MediaViewer { block: blockWindow.snapshot; controller: manager.controller }
        }
        Loader {
            id: contentLoader
            anchors.fill: parent
            active: Number(blockWindow.snapshot.rendererKind) !== 5 && Number(blockWindow.snapshot.rendererKind) !== 6
            sourceComponent: ScrollView {
                id: contentScroll
                anchors.fill: parent
                anchors.margins: 16
                contentWidth: availableWidth
                Design.BlockRenderer {
                    width: contentScroll.availableWidth
                    block: blockWindow.snapshot
                    controller: manager.controller
                    detached: true
                    onLinkActivated: (link) => { if (link.startsWith("https://") || link.startsWith("http://")) Qt.openUrlExternally(link) }
                }
            }
        }
        }
    }
}
