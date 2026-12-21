pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs as Dialogs
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

ColumnLayout {
    id: pane
    property bool chat: false
    readonly property var options: chat ? WallpaperStore.chat : WallpaperStore.home
    spacing: 14
    RowLayout {
        Layout.fillWidth: true
        Design.InterfaceLabel {
            Layout.fillWidth: true
            text: Design.UiText.get("背景")
            font.pixelSize: 18
            font.weight: Font.Medium
        }
        Design.DialogAction {
            text: Design.UiText.get("返回主题")
            onClicked: pane.back()
        }
    }
    signal back()
    RowLayout {
        spacing: 18
        Design.WorkbenchTab { text: Design.UiText.get("首页"); checked: !pane.chat; onClicked: pane.chat = false }
        Design.WorkbenchTab { text: Design.UiText.get("聊天"); checked: pane.chat; onClicked: pane.chat = true }
    }
    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: Math.max(132,Math.min(302,width*.45))
        color: Design.Theme.background
        Design.WallpaperSurface {
            id: preview
            anchors.fill: parent
            chat: pane.chat
            intensity: powerSlider.pressed ? Math.round(powerSlider.value) : pane.options.strength
        }
        Design.InterfaceLabel {
            anchors.centerIn: parent
            visible: !preview.sourceData
            text: Design.UiText.get("无背景")
            color: Design.Theme.secondary
        }
        Rectangle { anchors.fill: parent; color: "transparent"; border.color: Design.Theme.border }
    }
    Flow {
        Layout.fillWidth: true
        spacing: 8
        Repeater {
            model: ["跟随主题","无背景","极光松林","选择图片…","轻雪","微光粒子"]
            delegate: Design.DialogAction {
                required property int index
                required property string modelData
                text: Design.UiText.get(modelData)
                primary: pane.options.mode === index
                onClicked: {
                    if (index === 3) picker.open()
                    else WallpaperStore.choose(pane.chat, index, "")
                }
            }
        }
    }
    RowLayout {
        Layout.fillWidth: true
        Design.InterfaceLabel { text: Design.UiText.get("背景强度") }
        Slider {
            id: powerSlider
            Layout.fillWidth: true
            from: 0; to: 100; stepSize: 1
            value: pane.options.strength
            Accessible.name: Design.UiText.get("背景强度")
            // 拖动只更新预览，松手后一次落盘；键盘调节即时保存。
            onPressedChanged: if (!pressed) WallpaperStore.adjust(pane.chat, Math.round(value), pane.options.motion)
            onMoved: if (!pressed) WallpaperStore.adjust(pane.chat, Math.round(value), pane.options.motion)
        }
        Design.InterfaceLabel { text: Math.round(powerSlider.value) + "%"; Layout.preferredWidth: 44 }
    }
    RowLayout {
        Layout.fillWidth: true
        Design.InterfaceLabel { Layout.fillWidth: true; text: Design.UiText.get("播放动画") }
        Design.AppearanceSwitch {
            checked: pane.options.motion
            enabled: Design.Theme.motionEnabled && (preview.svg || preview.particles)
            Accessible.name: Design.UiText.get("播放动画")
            onToggled: WallpaperStore.adjust(pane.chat, pane.options.strength, checked)
        }
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        color: Design.Theme.secondary
        text: Design.UiText.get("支持 PNG、JPEG、WebP（12 MB）和 CSS 动画 SVG（768 KB）。聊天正文区域自动降低背景强度。")
    }
    Design.InterfaceLabel {
        visible: !!WallpaperStore.error
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        color: Design.Theme.warning
        text: Design.UiText.error(WallpaperStore.error)
    }
    Dialogs.FileDialog {
        id: picker
        nameFilters: ["SVG / PNG / JPEG / WebP (*.svg *.png *.jpg *.jpeg *.webp)"]
        onAccepted: WallpaperStore.choose(pane.chat, 3, selectedFile)
    }
}
