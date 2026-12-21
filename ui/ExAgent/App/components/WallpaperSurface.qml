pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import ExAgent.Chat
import ExAgent.App as Design

Item {
    id: surface
    property bool chat: false
    property int intensity: options.strength
    readonly property var options: chat ? WallpaperStore.chat : WallpaperStore.home
    readonly property var plugin: AppearanceRegistry.themes.find(t => t.id === AppearanceRegistry.theme)
    readonly property string sourceData: {
        if (particles) return "particles"
        if (options.mode === 1) return ""
        if (options.mode === 3) return options.image || ""
        const value = options.mode === 2 ? "aurora-forest" : plugin?.wallpapers?.[chat ? "chat" : "home"]
        return value === "aurora-forest" ? WallpaperStore.scene() : value || ""
    }
    readonly property bool particles: options.mode === 4 || options.mode === 5
    readonly property bool svg: sourceData.startsWith("data:image/svg+xml;base64,")
    readonly property bool shown: visible && width > 0 && height > 0 && !!sourceData && intensity > 0
        && !!Window.window && Window.window.visible && Window.window.visibility !== Window.Minimized
    // 背景不参与布局、选区或鼠标命中。隐藏页面不保留动画视图。
    enabled: false
    clip: true
    Loader {
        anchors.fill: parent
        active: surface.shown
        opacity: surface.intensity / 100
        sourceComponent: surface.particles ? ambient : surface.svg ? vector : bitmap
    }
    Component {
        id: ambient
        Design.AmbientParticles {
            snow: surface.options.mode === 4
            playing: surface.options.motion && Design.Theme.motionEnabled
        }
    }
    Component {
        id: bitmap
        Image {
            source: surface.sourceData
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: false
            autoTransform: true
            sourceSize.width: 2880
            sourceSize.height: 1800
        }
    }
    Component {
        id: vector
        Design.SvgWallpaper {
            imageData: surface.sourceData
            playing: surface.options.motion && Design.Theme.motionEnabled
        }
    }
    // 中间保留稳定的阅读底色，渐变只向左右边缘释放背景。
    Rectangle {
        anchors.fill: parent
        visible: surface.shown
        id: shade; readonly property real edge: Math.max(0.14, (width - Design.ChatPreferences.textWidth) / Math.max(width * 2, 1))
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Qt.alpha(Design.Theme.background, surface.chat ? .18 : 0) }
            GradientStop { position: shade.edge; color: Qt.alpha(Design.Theme.background, surface.chat ? .72 : .45) }
            GradientStop { position: 1 - shade.edge; color: Qt.alpha(Design.Theme.background, surface.chat ? .72 : .45) }
            GradientStop { position: 1; color: Qt.alpha(Design.Theme.background, surface.chat ? .18 : 0) }
        }
    }
}
