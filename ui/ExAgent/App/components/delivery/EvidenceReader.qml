pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ExAgent.App as Design

// 项目消息与会话侧栏共用阅读器，权限校验和证据分类仍由各自的报告入口完成。
Rectangle {
    id: root
    required property var delivery
    required property var groups
    required property string version
    property Flickable selectionView: null
    signal collapse()
    readonly property bool narrow: width < 440
    readonly property int inset: narrow ? 12 : 22
    readonly property int previewSize: 6
    readonly property int total: groups.reduce((sum,g) => sum + g.items.length,0)
    readonly property color tone: groups.some(g => g.attention) ? Design.Theme.warning : Design.Theme.accent
    // 宿主轮询会刷新对象，相同内容不能把用户正在阅读的长列表重新折叠。
    readonly property string contentKey: JSON.stringify([version,groups])
    onContentKeyChanged: { full = false; copied.stop() }
    color: Design.Theme.background
    border.color: Design.Theme.divider
    radius: 12
    implicitHeight: body.implicitHeight + 2
    function escaped(value) {
        return String(value).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/\r?\n/g,"<br>")
    }
    function copyAll() {
        if (!visible || !delivery.observing || delivery.controller.currentProjectId !== delivery.projectId) return
        const lines = groups.map(group => group.title + "\n" +
            group.items.map((entry, i) => (i+1) + ". " + entry).join("\n"))
        if (version) lines.unshift(Design.UiText.get("原交付") + "  " + version)
        delivery.controller.copyText(lines.join("\n\n"))
        copied.restart()
    }
    Timer { id: copied; interval: 1500 }
    property bool full: false
    readonly property int hiddenCount: root.groups.reduce((n,g) => n + Math.max(0,g.items.length-previewSize),0)
    ColumnLayout {
        id: body
        x: 1; y: 1; width: root.width - 2
        spacing: 0
        Rectangle {
            Layout.fillWidth: true; implicitHeight: 50
            color: Qt.tint(Design.Theme.background,Qt.alpha(root.tone,0.045))
            radius: 11
            RowLayout {
                anchors.fill: parent; anchors.leftMargin: root.inset; anchors.rightMargin: 8
                spacing: 6
                Design.Icon { visible: !root.narrow; name: "file"; color: root.tone }
                Design.InterfaceLabel {
                    Layout.minimumWidth: 0; Layout.maximumWidth: Math.max(60,root.width-235)
                    text: root.groups.length === 1 ? root.groups[0].title : Design.UiText.get("验收依据")
                    textFormat: Text.PlainText; elide: Text.ElideRight
                    font.pixelSize: Design.Theme.bodySize; font.weight: Font.DemiBold; color: Design.Theme.text
                }
                Rectangle {
                    visible: !root.narrow && root.total > 0
                    color: Qt.alpha(root.tone,0.10); radius: 10
                    implicitHeight: 20; implicitWidth: count.implicitWidth + 14
                    Design.InterfaceLabel {
                        id: count; anchors.centerIn: parent
                        text: root.total; font.pixelSize: Design.Theme.captionSize; font.weight: Font.DemiBold; color: root.tone
                    }
                }
                Item { Layout.fillWidth: true }
                Design.DialogAction {
                    quiet: true; palette.windowText: Design.Theme.secondary
                    text: Design.UiText.get(copied.running ? "已复制" : "复制全部")
                    onClicked: root.copyAll()
                }
                Rectangle { implicitHeight: 13; implicitWidth: 1; color: Design.Theme.border }
                Design.DialogAction {
                    quiet: true; palette.windowText: Design.Theme.accent
                    text: Design.UiText.get("收起")
                    onClicked: root.collapse()
                }
            }
        }
        // 一个文档支持跨行、跨条及跨组拖选，悬挂缩进让续行和正文对齐。
        Design.SelectableText {
            Layout.fillWidth: true; Layout.minimumWidth: 0
            Layout.leftMargin: root.inset; Layout.rightMargin: root.inset
            Layout.topMargin: 18; Layout.bottomMargin: 16
            fixedViewport: true
            selectionView: root.selectionView
            font.pixelSize: Design.Theme.bodySize
            color: Design.Theme.text
            textFormat: TextEdit.RichText
            wrapMode: TextEdit.Wrap
            text: (root.version ? '<p style="margin:0 0 12px 0;font-size:' + Design.Theme.captionSize + 'px;color:' + Design.Theme.secondary + '">' +
                root.escaped(Design.UiText.get("原交付版本") + "  " + root.version) + '</p>' : "") + root.groups.map(group => {
                const items = root.full ? group.items : group.items.slice(0,root.previewSize)
                const tone = group.attention ? Design.Theme.warning : Design.Theme.accent
                const heading = root.groups.length === 1 ? '' : '<p style="margin:8px 0 10px 0;font-weight:600;color:' + tone + '">' +
                    root.escaped(group.title) + ' &nbsp; ' + group.items.length + '</p>'
                return heading + items.map((entry,i) => {
                    const index = String(i+1).padStart(2,"0")
                    return '<p style="margin:0 0 12px 32px;text-indent:-32px;line-height:' + Design.Theme.bodyLineHeight + 'px"><span style="color:' +
                        Design.Theme.secondary + ';font-family:monospace;font-size:' + Design.Theme.captionSize + 'px">' + index + '&nbsp;&nbsp;</span>' + root.escaped(entry).replace(/^(AC[0-9]+|P[0-9]+-[0-9]+)(?=[：:｜ ])/,"<b>$1</b>") + '</p>'
                }).join("")
            }).join("")
        }
        Rectangle { visible: root.hiddenCount > 0; Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.divider }
        Design.DialogAction {
            Layout.alignment: Qt.AlignHCenter; Layout.topMargin: 5; Layout.bottomMargin: 5
            visible: root.hiddenCount > 0
            quiet: true; palette.windowText: Design.Theme.accent
            text: root.full ? Design.UiText.get("收起长列表") : Design.UiText.format("展开其余 %1 项",[root.hiddenCount])
            onClicked: root.full = !root.full
        }
    }
}
