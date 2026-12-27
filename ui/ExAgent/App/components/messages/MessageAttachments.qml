pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

// 只实例化可见附件；横纵比影响卡片宽度，长截图保留可辨识的预览尺寸。
ListView {
    id: root
    required property var attachments
    // 工具日志使用小方图，普通聊天附件保留按原图比例计算的宽度。
    property bool compact: false
    property bool questionImages: false
    readonly property bool singleImage: !compact && attachments.length === 1 && !!attachments[0].url && attachments[0].kind !== 2
    readonly property int tileHeight: compact ? 80 : singleImage ? 146 : 112
    function thumbnailWidth(item) {
        const ratio = Number(item.width || 1) / Math.max(1, Number(item.height || 1))
        return singleImage ? Math.max(108, Math.min(340, Math.ceil((tileHeight - 10) * ratio) + 10))
                           : Math.max(88, Math.min(210, tileHeight * ratio))
    }
    // 宽度只依赖附件元数据，避免异步缩略图加载时整组图片跳动。
    readonly property real stripWidth: questionImages
        ? attachments.reduce((sum, item) => sum + thumbnailWidth(item), 0) + Math.max(0, attachments.length - 1) * spacing : 0
    signal imageRequested(var image)
    implicitHeight: attachments.length > 0 ? tileHeight + 4 : 0
    orientation: ListView.Horizontal
    spacing: 8; clip: true; reuseItems: true; cacheBuffer: 240
    boundsBehavior: Flickable.StopAtBounds
    model: attachments
    delegate: Loader {
        id: tile
        required property var modelData
        width: root.singleImage ? root.width : modelData.kind===2 ? 210 : root.compact ? root.tileHeight : root.thumbnailWidth(modelData)
        height: root.tileHeight
        sourceComponent: modelData.kind===2 ? fileCard : !modelData.url || Design.BlockRendererRegistry.messageKind("Image") !== 5 ? missing : root.singleImage && !root.questionImages ? designCard : imageCard
        Component { id: missing; Design.UnknownBlockRenderer {} }
        Component { id: designCard; Design.DesignAttachmentPlugin {
            attachment: tile.modelData
            onInspect: root.imageRequested(tile.modelData)
        } }
        Component {id:imageCard;Design.ImageTile {
            source:tile.modelData.url;label:tile.modelData.name||"图片"
            onActivated:root.imageRequested(tile.modelData)
        }}
        Component {id:fileCard;Rectangle {
            color:Design.Theme.surface;radius:Design.Theme.controlRadius;border.color:Design.Theme.border
            Column {anchors.fill:parent;anchors.margins:12;spacing:8
                Label {width:parent.width;text:tile.modelData.name||Design.UiText.get("文件附件");textFormat:Text.PlainText;elide:Text.ElideMiddle;color:Design.Theme.text}
                Label {text:Math.ceil(Number(tile.modelData.size||0)/1024)+" KiB";font.pixelSize:Design.Theme.captionSize;color:Design.Theme.secondary}
                Label {text:Design.UiText.get("已保存在会话中");font.pixelSize:Design.Theme.captionSize;color:Design.Theme.secondary}
            }
        }}
    }
    ScrollBar.horizontal: ScrollBar { height: 3; policy: ScrollBar.AsNeeded }
}
