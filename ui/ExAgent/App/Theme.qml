pragma Singleton
import QtQuick
import ExAgent.Chat

QtObject {
    readonly property bool dark: AppearanceRegistry.dark
    // 展开、收起、设置及会话导航共用主题侧栏色。自定义主题按实际底色核对文字对比度。
    // 只让面板底色透出下层主题，正文和图标不参与透明度合成。浮层下可能有文字，降低透过率。
    function veil(base: color, strength: real, coverage: real): color {
        return Qt.alpha(Qt.tint(base, Qt.alpha(accent, strength)), coverage)
    }
    readonly property color railTop: Qt.tint(sidebar, Qt.alpha(accent, dark ? .085 : .045))
    readonly property color railBackground: veil(sidebar, dark ? .038 : .018, .88)
    readonly property color titleGlass: veil(surface, dark ? .04 : .018, .90)
    readonly property color panelGlass: veil(background, dark ? .045 : .021, .97)
    readonly property color editorGlass: veil(tokens.composer, dark ? .045 : .022, dark ? .94 : .90)
    readonly property color editorEdge: Qt.tint(tokens.composerBorder, Qt.alpha(accent, .13))
    readonly property color railText: readableForeground(sidebar, text, background)
    readonly property color railSecondary: readableForeground(sidebar, secondary, background)
    readonly property color railHover: Qt.tint(hover, Qt.alpha(accent, 0.075))
    // 半透明选中底色按叠加后的导航背景计算对比度，深色主题提高选中亮度。
    readonly property color railSelected: Qt.alpha(accent, dark ? .28 : .14)
    readonly property color railSelectedText: readableForeground(railSelected, Qt.tint(text, Qt.alpha(accent, .42)), railTop)
    readonly property color railFocus: readableForeground(sidebar, accent, background)
    readonly property color railWarning: readableForeground(sidebar, warning, background)
    // 主题包缺少成功色时保留可读的强调色。封面和粒子均由当前主题派生。
    readonly property color successInk: tokens.diffAdded || accent
    readonly property color success: readableForeground(background, successInk, surface)
    readonly property color coverBase: Qt.darker(accent, dark ? 2.1 : 1.6)
    readonly property color coverEdge: Qt.darker(accent, dark ? 1.45 : 1.04)
    readonly property color coverInk: readableForeground(coverBase, accentForeground, background)
    readonly property color particle: Qt.tint(accent, Qt.alpha(text, dark ? 0.26 : 0.08))
    readonly property color messageSurface: Qt.tint(surface, Qt.alpha(accent, dark ? 0.18 : 0.085))
    readonly property color messageInk: readableForeground(messageSurface, text, surface)
    function navigationInk(key, selected) {
        if (selected) return railSelectedText
        return key === "folder" || key === "folderOpen" ? railFocus : railSecondary
    }
    readonly property var metrics: AppearanceRegistry.metrics
    readonly property var typography: AppearanceRegistry.typography
    readonly property var tokens: AppearanceRegistry.colors
    readonly property var syntaxPalette: ({
        syntaxKeyword: tokens.syntaxKeyword || tokens.accent,
        syntaxString: tokens.syntaxString || "",
        syntaxType: tokens.syntaxType || "",
        syntaxComment: tokens.syntaxComment || tokens.secondary,
        syntaxNumber: tokens.syntaxNumber || "",
        syntaxFunction: tokens.syntaxFunction || ""
    })
    // 终端输出保持深色可读性；外框复用当前深色主题或内置石墨主题。
    readonly property var lightSurfaceTokens: AppearanceRegistry.lightSurfaceColors
    readonly property var terminalTokens: AppearanceRegistry.darkSurfaceColors
    // 图片查看器保持深色底，控件配色跟随同一深色主题配置。
    readonly property var mediaTokens: AppearanceRegistry.darkSurfaceColors
    // 平台控件可能覆盖继承的前景色；不足4.5:1时按实际底色选择可读文字。
    // 先保留有效主题颜色，仅修正不可辨识的组合，避免逐页补丁。
    function readableForeground(background, preferred, surface) {
        function blend(top, bottom) {
            return Qt.rgba(top.r * top.a + bottom.r * (1-top.a), top.g * top.a + bottom.g * (1-top.a), top.b * top.a + bottom.b * (1-top.a), 1)
        }
        function luminance(color) {
            function linear(value) { return value <= 0.04045 ? value / 12.92 : Math.pow((value+0.055)/1.055, 2.4) }
            return 0.2126*linear(color.r)+0.7152*linear(color.g)+0.0722*linear(color.b)
        }
        function contrast(a, b) { return (Math.max(a,b)+0.05)/(Math.min(a,b)+0.05) }
        const base=blend(background,surface)
        const light=luminance(base)
        if (contrast(luminance(blend(preferred,base)),light)>=4.5) return preferred
        return contrast(1,light)>=contrast(0,light) ? Qt.rgba(1,1,1,1) : Qt.rgba(0,0,0,1)
    }
    function toggle() { AppearanceRegistry.theme = dark ? "light" : "dark" }
    readonly property var dialogWidths: [440, 480, 720, 960]
    // 弹窗外框尺寸只按档位和可用屏幕确定，不能跟随内容数量变化。
    readonly property var dialogHeights: [360, 480, 640, 720]
    readonly property int dialogConfirmHeight: 280
    readonly property int dialogPadding: metrics.dialogPadding
    readonly property int dialogRadius: metrics.dialogRadius
    readonly property int dialogTitleSize: Math.max(bodySize, Math.min(metrics.dialogTitleSize, pageTitleSize))
    readonly property int dialogButtonHeight: metrics.dialogButtonHeight
    readonly property int dialogButtonGap: metrics.dialogButtonGap
    readonly property int dialogHeaderGap: metrics.dialogHeaderGap
    readonly property int dialogFooterPadding: metrics.dialogFooterPadding
    readonly property int dialogScreenMargin: metrics.dialogScreenMargin
    readonly property bool motionEnabled: AppearanceRegistry.motionEnabled
    readonly property int pressDuration: motionEnabled ? metrics.pressDuration : 0
    readonly property int disclosureDuration: motionEnabled ? metrics.disclosureDuration : 0
    // 会话内容与交互控件分层，保留主题包对控件圆角的定制。
    readonly property int messageRadius: Math.min(16, controlRadius + 9)
    readonly property int composerRadius: Math.min(18, controlRadius + 11)
    readonly property int controlRadius: metrics.controlRadius
    readonly property int controlHeight: metrics.controlHeight
    // 界面、消息与文档共用用户选择的正文字号。徽标受固定容器限制，编辑器和终端保留各自偏好。
    readonly property int bodySize: metrics.bodySize
    readonly property int captionSize: Math.max(12, bodySize - 1)
    readonly property int compactSize: Math.min(13, Math.max(11, bodySize - 2))
    readonly property int badgeSize: Math.min(11, bodySize - 3)
    readonly property int sectionSize: bodySize + 1
    readonly property int pageTitleSize: bodySize + 3
    readonly property int displaySize: bodySize + 5
    readonly property int readingSize: Math.max(19, bodySize + 4)
    readonly property int bodyLineHeight: Math.round(bodySize * 1.7)
    readonly property color picker: tokens.picker
    readonly property color background: tokens.background
    readonly property color sidebar: tokens.sidebar
    readonly property color surface: tokens.surface
    readonly property color hover: tokens.hover
    readonly property color border: tokens.border
    // 结构分隔弱于输入边框，保持焦点和选中态的主题色。
    readonly property color divider: Qt.tint(surface, Qt.rgba(border.r, border.g, border.b, 0.62))
    readonly property color text: tokens.text
    readonly property color secondary: tokens.secondary
    readonly property color muted: tokens.muted
    readonly property color code: tokens.code
    readonly property color selected: tokens.selected
    readonly property color accent: tokens.accent
    // 主题包键保持兼容；QML 属性避开 on 前缀，防止被解析为信号处理器。
    readonly property color accentForeground: tokens["onAccent"]
    readonly property color danger: tokens.danger
    readonly property color warning: tokens.warning
    // 优先保留用户字体，没有安装设计字体的机器由平台提供完整中文回退。
    readonly property string font: typography.font || (Qt.fontFamilies().includes("Noto Sans SC")
        ? "Noto Sans SC" : (Qt.platform.os === "osx" ? ".AppleSystemUIFont" : "Sans Serif"))
    readonly property string monoFont: typography.monoFont || (Qt.platform.os === "osx" ? "Menlo" : "monospace")
}
