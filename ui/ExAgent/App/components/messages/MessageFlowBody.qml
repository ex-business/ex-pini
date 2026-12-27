pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
import "FlowFormats.js" as Formats
import "EvidenceReceipt.js" as Evidence
import "MessageFlowPresentation.js" as Presentation

// 消息仍保留在原时间线中；折叠只影响阅读，复制始终取完整原文。
ColumnLayout {
    id: root
    required property var controller
    property string source: ""
    required property string threadSession
    property string evidenceTask: ""
    property string identity: ""
    property bool raw: false
    property bool showActions: true
    property bool collapsible: true
    property var opened: ({})
    readonly property var sections: Formats.parts(source)
    readonly property bool supported: sections.every(item => Design.BlockRendererRegistry.messageKind(item.format) !== 0)
    readonly property bool showRaw: raw && supported
    property bool externalRaw: false
    onIdentityChanged: { opened = ({}); if (!externalRaw) raw = false }
    function toggle(index) {
        const next = Object.assign({}, opened);
        next[index] = !next[index]; opened = next;
    }
    spacing: 12
    RowLayout {
        visible: root.supported && root.showActions && (root.source.length > 1600 || root.sections.length > 1)
        Layout.fillWidth: true
        Item { Layout.fillWidth: true }
        Design.DialogAction { quiet: true; text: Design.UiText.get(root.raw ? "排版阅读" : "查看原文"); onClicked: root.raw = !root.raw }
        Design.IconButton { iconName: "copy"; tooltip: Design.UiText.get("复制完整消息"); onClicked: root.controller.copyText(root.source) }
    }
    TextArea {
        visible: root.showRaw
        Layout.fillWidth: true
        text: root.showRaw ? root.source : ""; readOnly: true; selectByMouse: true
        textFormat: TextEdit.PlainText; wrapMode: TextEdit.Wrap
        color: Design.Theme.text; font.family: Design.Theme.monoFont
        background: Rectangle { color: Design.Theme.surface; radius: Design.Theme.controlRadius }
    }
    Design.StreamBlockRepeater {
        slotCount: root.showRaw ? 0 : root.sections.length
        delegate: ColumnLayout {
            id: part
            readonly property var sectionData: root.sections[index] || ({format: "", body: ""})
            required property int index
            readonly property int pluginKind: Design.BlockRendererRegistry.messageKind(sectionData.format)
            readonly property bool unsupported: pluginKind === 0
            readonly property var review: !unsupported && sectionData.format === "JSON" ? Evidence.presentation(sectionData.body) : null
            readonly property bool formatted: sectionData.format === "Markdown" || sectionData.format === "JSON"
            readonly property bool longBody: root.collapsible && sectionData.body.length > 1600
            readonly property bool expanded: review ? true : (formatted || longBody) ? (longBody === !!root.opened[index]) : true
            Layout.fillWidth: true
            spacing: 10
            Design.FlowDisclosure {
                visible: part.formatted && !part.unsupported && !part.review
                Layout.fillWidth: true
                label: part.sectionData.format; expanded: part.expanded
                onClicked: root.toggle(part.index)
            }
            Design.InterfaceLabel {
                visible: !part.expanded && !part.formatted && !part.unsupported
                Layout.fillWidth: true
                text: part.sectionData.body.slice(0, 240).trim() + "…"
                textFormat: Text.PlainText; wrapMode: Text.Wrap; maximumLineCount: 4; elide: Text.ElideRight
                color: Design.Theme.secondary
            }
            Loader {
                // 仅已有的长 Markdown / 普通回复提供专注阅读，JSON、工具和未知格式沿用原入口。
                readonly property string prose: part.longBody && part.pluginKind === 1 && part.sectionData.format !== "JSON"
                    && part.sectionData.body.length <= 128 * 1024 ? Presentation.readable(part.sectionData.body) : ""
                id: longSection
                active: !!prose && prose.length <= 128 * 1024
                visible: active
                sourceComponent: Design.LongMessageAction {
                    controller: root.controller
                    identity: root.identity + ":section:" + part.index
                    session: root.threadSession
                    evidenceTask: root.evidenceTask
                    source: longSection.prose
                }
            }
            // 收起时不创建富文本对象，避免隐藏的长代码仍参与排版。
            Loader {
                Layout.fillWidth: true
                id: sectionBody
                Design.DisclosureEntrance { surface: sectionBody; contentKey: root.identity; expanded: part.expanded; contentReady: sectionBody.status === Loader.Ready }
                active: (part.expanded || part.unsupported) && !!part.sectionData.body.trim()
                sourceComponent: part.unsupported ? unavailable : part.pluginKind === 2 && !part.review ? jsonPlugin : markdownPlugin
                Component { id: unavailable; Design.UnknownBlockRenderer {} }
                Component {
                    id: jsonPlugin
                    Design.CodeBlock {
                        controller: root.controller
                        threadSession: root.threadSession
                        windowAllowed: !!root.threadSession && !root.controller.previewMode
                        messageId: root.identity
                        blockIndex: part.index
                        language: "json"
                        code: Formats.displayBlock({text:part.sectionData.body}, "JSON").text
                        maximumCodeHeight: 320
                    }
                }
                Component {
                    id: markdownPlugin
                    Design.ProjectTaskResult {
                        inMessage: true
                        proseSize: Design.Theme.bodySize
                        controller: root.controller
                        threadSession: root.threadSession
                        codeWindowAllowed: !!root.threadSession && !root.controller.previewMode
                        review: part.review
                        source: part.review ? part.sectionData.body : Presentation.readable(part.sectionData.body)
                        identity: root.identity + ":section:" + part.index
                        evidenceTask: root.evidenceTask
                    }
                }
            }
            Design.DialogAction {
                visible: part.longBody && !part.formatted && !part.unsupported
                quiet: true
                text: Design.UiText.get(part.expanded ? "收起内容" : "展开完整内容")
                onClicked: root.toggle(part.index)
            }
        }
    }
}
