pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 普通长回复复用成果阅读交互。消息仍属于原列表，离开来源或行项回收时销毁全文与选区。
Design.DialogAction {
    id: readerAction
    required property var controller
    required property string source
    property string evidenceTask: ""
    required property string identity
    required property string session
    readonly property string key: identity ? JSON.stringify(["message", session, identity, source.length]) : ""
    quiet: true
    text: Design.UiText.get("阅读长消息")
    onClicked: viewer.active = true
    onVisibleChanged: if (viewer && !visible) viewer.active = false
    onEnabledChanged: if (viewer && !enabled) viewer.active = false
    onSourceChanged: if (viewer) viewer.active = false
    onKeyChanged: if (viewer) viewer.active = false
    Loader {
        id: viewer
        active: false
        sourceComponent: Design.WorkbenchDialog {
            id: dialog
            sizeClass: Design.WorkbenchDialog.Tool
            title: Design.UiText.get("阅读长消息")
            parent: readerAction.Overlay.overlay
            modal: true
            anchors.centerIn: Overlay.overlay
            Component.onCompleted: open()
            onClosed: viewer.active = false
            function locate(name) {
                const at = prose.headingLocation(name)
                const viewport = reading.viewport
                if (!at || !viewport) return
                reading.interrupt()
                const top = at.item.mapToItem(viewport.contentItem, 0, at.y).y
                viewport.contentY = Math.max(0, Math.min(reading.range, top))
                at.item.forceActiveFocus()
            }
            contentItem: ColumnLayout {
                spacing: 10
                Design.DocumentReadingStrip {
                    id: reading
                    viewport: body.contentItem as Flickable
                    identity: readerAction.key
                    results: [prose]
                    entries: prose.headings
                    onHeadingRequested: entry => dialog.locate(entry.name)
                }
                Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
                ScrollView {
                    id: body
                    Layout.fillWidth: true; Layout.fillHeight: true
                    contentWidth: availableWidth
                    clip: true
                    Design.ProjectTaskResult {
                        id: prose
                        width: Math.max(0, Math.min(body.availableWidth - (body.availableWidth >= 560 ? 48 : 0), 720))
                        x: (body.availableWidth - width) / 2
                        controller: readerAction.controller
                        identity: readerAction.identity
                        evidenceTask: readerAction.evidenceTask
                        evidenceMessage: readerAction.evidenceTask ? "" : readerAction.identity
                        threadSession: readerAction.session
                        codeWindowAllowed: !!readerAction.session && !readerAction.controller.previewMode
                        source: readerAction.source
                        proseSize: reading.proseSize
                        onHeadingRequested: name => dialog.locate(name)
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    // 普通讨论消息没有成果引用授权，只复用已提供的复制能力。
                    Design.DialogAction {
                        text: Design.UiText.get("复制选中文字")
                        enabled: !!prose.selectedText
                        quiet: true
                        onClicked: readerAction.controller.copyText(prose.selectedText)
                    }
                    Item { Layout.fillWidth: true }
                    Design.DialogAction {
                        text: Design.UiText.get("完成")
                        primary: true
                        onClicked: dialog.close()
                    }
                }
            }
        }
    }
}
