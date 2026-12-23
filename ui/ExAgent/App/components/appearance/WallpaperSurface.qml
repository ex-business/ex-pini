pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import QtQuick.Effects
import ExAgent.Chat
import ExAgent.App as Design

Item {
    id: surface
    property bool chat: false
    property bool particlesOnly: false
    property bool drawParticles: true
    property int intensity: options.strength
    property var options: chat ? WallpaperStore.chat : WallpaperStore.home
    readonly property var plugin: AppearanceRegistry.themes.find(t => t.id === AppearanceRegistry.theme)
    readonly property string sourceData: {
        if (particlesOnly || options.mode === 1) return ""
        if (options.mode === 3) return options.image || ""
        const value = options.mode === 2 ? "aurora-forest" : plugin?.wallpapers?.[chat ? "chat" : "home"]
        return value === "aurora-forest" ? WallpaperStore.scene() : value || ""
    }
    readonly property bool particles: drawParticles && options.effect > 0
    readonly property bool svg: sourceData.startsWith("data:image/svg+xml;base64,")
    readonly property bool shown: visible && width > 0 && height > 0 && (!!sourceData || particles) && intensity > 0
        && !!Window.window && Window.window.visible && Window.window.visibility !== Window.Minimized
    // 背景不参与布局、选区或鼠标命中。隐藏页面不保留动画视图。
    // 在容器上被动观察指针，正文滚动、链接和选区仍由原控件接收。
    readonly property bool interactive: animate && particles && !!options.interact
    HoverHandler {
        id: pointer
        parent: surface.parent
        enabled: surface.interactive
        blocking: false
    }
    TapHandler {
        parent: surface.parent
        enabled: surface.interactive
        gesturePolicy: TapHandler.DragThreshold
        onTapped: point => {
            const p = surface.mapFromItem(parent, point.position.x, point.position.y)
            const field = flecks.item as Design.AmbientParticles
            if (field && surface.contains(p)) field.scatter(p)
        }
    }
    clip: true
    readonly property bool animate: shown && !!options.motion && Design.Theme.motionEnabled
    // 只在装饰层改变透明度，消息、附件和输入区域始终保持清晰。
    property real pulse: 1
    SequentialAnimation on pulse {
        running: surface.animate && !!surface.options.fade
        loops: Animation.Infinite
        NumberAnimation { to: 0.46; duration: 3600; easing.type: Easing.InOutSine }
        NumberAnimation { to: 1; duration: 3600; easing.type: Easing.InOutSine }
    }
    Item {
        anchors.fill: parent
        opacity: surface.intensity / 100 * (surface.animate && surface.options.fade ? surface.pulse : 1)
        Behavior on opacity {
            enabled: !surface.options.fade && Design.Theme.motionEnabled
            NumberAnimation { duration: 150 }
        }
        Loader {
            anchors.fill: parent
            active: surface.shown && !!surface.sourceData
            sourceComponent: surface.svg ? vector : bitmap
            // 磨砂仅作用于底图，粒子保持锐利。关闭时不建立离屏纹理。
            layer.enabled: active && surface.options.blur > 0
            layer.effect: MultiEffect {
                blurEnabled: true
                blur: surface.options.blur / 100
                blurMax: 40
                autoPaddingEnabled: false
            }
        }
        Loader {
            anchors.fill: parent
            id: flecks
            active: surface.shown && surface.particles
            sourceComponent: Design.AmbientParticles {
                cursor: surface.interactive && pointer.hovered
                    ? surface.mapFromItem(pointer.parent,pointer.point.position.x,pointer.point.position.y) : Qt.point(-500,-500)
                interactive: surface.interactive
                snow: surface.options.effect === 1
                playing: surface.animate
                density: surface.options.density
                speed: surface.options.speed
                diameter: surface.options.size
            }
        }
    }
    Rectangle {
        anchors.fill: parent
        visible: !surface.particlesOnly && surface.shown && surface.options.blur > 0
        color: Qt.alpha(Design.Theme.surface, surface.options.blur * .002)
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
            playing: surface.animate
        }
    }
    // 中间保留稳定的阅读底色，渐变只向左右边缘释放背景。
    Rectangle {
        anchors.fill: parent
        visible: !surface.particlesOnly && surface.shown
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
