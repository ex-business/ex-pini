pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Dialogs as Dialogs
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

ColumnLayout {
    id: pane
    property bool chat: false
    readonly property var options: chat ? WallpaperStore.chat : WallpaperStore.home
    function change(field, number) {
        const patch = {}
        patch[field] = number
        WallpaperStore.configure(chat, patch, options.revision)
    }
    spacing: 12
    RowLayout {
        Layout.fillWidth: true
        Design.InterfaceLabel {
            Layout.fillWidth: true
            text: Design.UiText.get("背景")
            font.pixelSize: Design.Theme.sectionSize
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
        Layout.preferredHeight: Math.max(120,Math.min(218,width*.35))
        color: Design.Theme.background
        Design.WallpaperSurface {
            id: scenePreview
            anchors.fill: parent
            chat: pane.chat
            options: Object.assign({}, pane.options, {
                strength: strength.preview, blur: blur.preview, density: density.preview,
                size: diameter.preview, speed: speed.preview
            })
        }
        Design.InterfaceLabel {
            anchors.centerIn: parent
            visible: !scenePreview.sourceData && !scenePreview.particles
            text: Design.UiText.get("无背景")
            color: Design.Theme.secondary
        }
        Rectangle { anchors.fill: parent; color: "transparent"; border.color: Design.Theme.border }
    }
    Flow {
        Layout.fillWidth: true
        spacing: 8
        Repeater {
            model: ["跟随主题","无背景","极光松林","选择图片…"]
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
    Flow {
        Layout.fillWidth: true
        spacing: 8
        Design.InterfaceLabel { text: Design.UiText.get("叠加效果"); height: 32; verticalAlignment: Text.AlignVCenter }
        Repeater {
            model: ["无","轻雪","微光粒子"]
            delegate: Design.DialogAction {
                required property int index
                required property string modelData
                text: Design.UiText.get(modelData)
                primary: pane.options.effect === index
                onClicked: pane.change("effect", index)
            }
        }
    }
    Design.WallpaperControl {
        id: strength
        Layout.fillWidth: true
        label: Design.UiText.get("背景强度")
        minimum: 0; maximum: 100; suffix: "%"; current: pane.options.strength
        onEdited: n => pane.change("strength",n)
    }
    GridLayout {
        Layout.fillWidth: true
        columns: width >= 650 ? 2 : 1
        columnSpacing: 22
        Design.WallpaperControl {
            id: density
            Layout.fillWidth: true
            enabled: scenePreview.particles
            label: Design.UiText.get("粒子密度")
            minimum: 8; maximum: 128; current: pane.options.density
            onEdited: n => pane.change("density",n)
        }
        Design.WallpaperControl {
            id: speed
            Layout.fillWidth: true
            enabled: scenePreview.particles
            label: Design.UiText.get("速度")
            minimum: 25; maximum: 250; suffix: "%"; current: pane.options.speed
            onEdited: n => pane.change("speed",n)
        }
        Design.WallpaperControl {
            id: diameter
            Layout.fillWidth: true
            enabled: scenePreview.particles
            label: Design.UiText.get("大小")
            minimum: 2; maximum: 12; suffix: " px"; current: pane.options.size
            onEdited: n => pane.change("size",n)
        }
        Design.WallpaperControl {
            id: blur
            Layout.fillWidth: true
            enabled: !!scenePreview.sourceData
            label: Design.UiText.get("磨砂强度")
            minimum: 0; maximum: 100; suffix: "%"; current: pane.options.blur
            onEdited: n => pane.change("blur",n)
        }
    }
    Flow {
        Layout.fillWidth: true
        spacing: 18
        Repeater {
            model: ["播放动画","透明度渐变","随机互动"]
            delegate: RowLayout {
                required property int index
                required property string modelData
                Design.InterfaceLabel { id: title; text: Design.UiText.get(parent.modelData) }
                Design.AppearanceSwitch {
                    id: toggle
                    readonly property string keyName: parent.index === 0 ? "motion" : parent.index === 1 ? "fade" : "interact"
                    checked: !!pane.options[keyName]
                    enabled: Design.Theme.motionEnabled && (parent.index === 0 || !!pane.options.motion)
                        && (parent.index !== 2 || scenePreview.particles)
                    Accessible.name: title.text
                    onToggled: pane.change(keyName, checked ? 1 : 0)
                }
            }
        }
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        text: Design.UiText.get("聊天输入 /外观 预览设置，或输入 /AI外观 描述你的偏好。")
        wrapMode: Text.Wrap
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
