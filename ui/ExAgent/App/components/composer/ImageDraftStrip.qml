pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs as Dialogs
import ExAgent.Chat
import ExAgent.App as Design

// 所有入口只读当前归属的缩略图；原图在提交时由调用方取出，不能从预览反推发送内容。
ColumnLayout {
    id: root
    required property string owner
    property bool accepting: true
    signal added()
    readonly property var entries: {
        const revision = ChatImageDrafts.revision
        return owner ? ChatImageDrafts.previews(owner) : []
    }
    readonly property bool hasImages: entries.length > 0
    readonly property bool busy: {
        const revision = ChatImageDrafts.revision
        return !!owner && ChatImageDrafts.busy(owner)
    }
    readonly property string errorText: {
        const revision = ChatImageDrafts.revision
        return owner ? ChatImageDrafts.error(owner) : ""
    }
    readonly property bool canAdd: enabled && accepting && !!owner && !busy
    visible: hasImages || busy || !!errorText
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    spacing: 4
    function choose() {
        if (!canAdd || picker.visible) return
        picker.target = owner
        picker.open()
    }
    function paste() {
        if (!canAdd || !ChatImageDrafts.canPaste) return false
        const target = owner
        if (!ChatImageDrafts.paste(target)) return false
        if (target === owner) added()
        return true
    }
    onOwnerChanged: {
        // 文件对话框可能在切换会话后才返回，旧选择永远不能转入新会话。
        if (!picker) return
        picker.target = ""
        if (picker.visible) picker.close()
        if (lightbox?.visible) lightbox.close()
    }
    onVisibleChanged: if (!visible && lightbox?.visible) lightbox.close()
    Dialogs.FileDialog {
        id: picker
        property string target: ""
        title: Design.UiText.get("添加图片")
        fileMode: Dialogs.FileDialog.OpenFile
        nameFilters: ["PNG / JPEG / WebP (*.png *.jpg *.jpeg *.webp *.PNG *.JPG *.JPEG *.WEBP)"]
        onAccepted: {
            if (!root.canAdd || !target || target !== root.owner) return
            ChatImageDrafts.add(target, selectedFile)
            if (target === root.owner) root.added()
        }
    }
    RowLayout {
        visible: root.hasImages
        Layout.fillWidth: true
        spacing: 8
        ListView {
            id: thumbnails
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: 0
            Layout.preferredHeight: 68
            clip: true
            orientation: ListView.Horizontal
            spacing: 8
            model: root.entries
            ScrollBar.horizontal: ScrollBar {}
            Popup {
                id: lightbox
                property int current: -1
                readonly property var entry: root.entries[current]
                parent: root.Overlay.overlay
                anchors.centerIn: parent
                width: Math.min(680, Math.max(0, (parent?.width || 0) - 48))
                height: Math.min(520, Math.max(0, (parent?.height || 0) - 48))
                modal: true
                focus: true
                padding: 14
                onClosed: current = -1
                background: Rectangle { color: Design.Theme.surface; radius: Design.Theme.messageRadius }
                contentItem: ColumnLayout {
                    RowLayout {
                        Layout.fillWidth: true
                        Design.InterfaceLabel {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            textFormat: Text.PlainText
                            elide: Text.ElideMiddle
                            font.pixelSize: Design.Theme.bodySize
                            color: Design.Theme.text
                            text: lightbox.entry?.name || Design.UiText.get("图片预览")
                        }
                        Design.IconButton { iconName: "close"; tooltip: Design.UiText.get("关闭"); onClicked: lightbox.close() }
                    }
                    Image {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumWidth: 0
                        Layout.minimumHeight: 0
                        source: lightbox.visible && lightbox.entry ? ChatImageDrafts.largePreview(root.owner, lightbox.current) : ""
                        asynchronous: true
                        sourceSize: Qt.size(1280, 960)
                        cache: false
                        fillMode: Image.PreserveAspectFit
                    }
                }
            }
            delegate: Item {
                id: tile
                required property var modelData
                required property int index
                width: 66
                height: 64
                AbstractButton {
                    id: thumbnail
                    y: 4
                    width: 60
                    height: 58
                    padding: 3
                    hoverEnabled: true
                    Accessible.name: Design.UiText.get("预览图片") + " " + (tile.modelData.name || "")
                    onClicked: {
                        lightbox.current = tile.index
                        lightbox.open()
                    }
                    background: Rectangle {
                        radius: Design.Theme.controlRadius
                        color: Design.Theme.surface
                        border.color: thumbnail.visualFocus || thumbnail.hovered ? Design.Theme.accent : Design.Theme.border
                    }
                    contentItem: Image {
                        source: tile.modelData.preview
                        fillMode: Image.PreserveAspectFit
                        cache: false
                    }
                }
                Design.IconButton {
                    id: removeButton
                    anchors.right: parent.right
                    implicitWidth: 22
                    implicitHeight: 22
                    iconName: "close"
                    iconSize: 13
                    tooltip: Design.UiText.get("移除图片")
                    enabled: !root.busy
                    background: Rectangle {
                        color: Design.Theme.surface
                        border.color: removeButton.visualFocus ? Design.Theme.accent : Design.Theme.border
                        radius: width / 2
                    }
                    onClicked: ChatImageDrafts.remove(root.owner, tile.index)
                }
            }
        }
        Design.IconButton {
            enabled: root.canAdd
            tooltip: Design.UiText.get("继续添加图片")
            iconName: "image"
            iconSize: 18
            iconColor: Design.Theme.accent
            onClicked: root.choose()
        }
    }
    RowLayout {
        Layout.fillWidth: true
        visible: root.busy || !!root.errorText
        Design.InterfaceLabel {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: root.busy ? Design.Theme.secondary : Design.Theme.warning
            font.pixelSize: Design.Theme.captionSize
            text: root.busy ? Design.UiText.get("正在读取图片…") : root.errorText
        }
        Design.DialogAction {
            visible: !root.busy && !!root.errorText
            text: Design.UiText.get(root.hasImages ? "忽略失败项" : "关闭提示")
            quiet: true
            onClicked: ChatImageDrafts.dismissError(root.owner)
        }
    }
}
