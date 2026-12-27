pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 仅接受宿主已登记的附件；文字里的文件路径与远程 URL 不能直接交给图片解码器。
Item {
    id: preview
    required property var attachment
    signal inspect()
    Design.ImageTile {
        anchors.fill: parent
        source: preview.attachment.url
        label: preview.attachment.name || Design.UiText.get("图片")
        onActivated: preview.inspect()
    }
    Rectangle {
        anchors.bottom: parent.bottom; anchors.left: parent.left
        anchors.margins: 8; height: 24; radius: Design.Theme.controlRadius
        width: Math.max(0, Math.min(parent.width - 16, caption.implicitWidth + 16))
        color: Design.Theme.surface
        Design.InterfaceLabel {
            id: caption; anchors.centerIn: parent; width: Math.max(0, parent.width - 16)
            text: (preview.attachment.name || Design.UiText.get("图片")) + "   ·   " + Design.UiText.get("查看大图")
            font.pixelSize: Design.Theme.captionSize; textFormat: Text.PlainText; elide: Text.ElideMiddle
        }
    }
}
