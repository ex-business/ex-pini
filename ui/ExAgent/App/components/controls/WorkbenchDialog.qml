pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import ExAgent.App as Design

// 弹窗实例只选择尺寸档位和业务内容，视觉参数统一从 Theme 获取。
Dialog {
    id: panel
    property bool centered: false
    x: centered && parent ? (parent.width - width) / 2 : 0
    y: centered && parent ? (parent.height - height) / 2 : 0
    property bool darkSurface: Design.Theme.dark
    readonly property var surfaceTokens: darkSurface ? Design.Theme.terminalTokens : Design.Theme.lightSurfaceTokens
    readonly property color warningSurface: surfaceTokens.panelWarningSurface
    readonly property color warningBorder: surfaceTokens.panelWarningBorder
    enum SizeClass { Compact=0, Normal=1, Wide=2, Tool=3 }
    property int sizeClass: WorkbenchDialog.Normal
    width: Math.min(Design.Theme.dialogWidths[sizeClass] || Design.Theme.dialogWidths[1], Overlay.overlay ? Math.max(240,Overlay.overlay.width-2*Design.Theme.dialogScreenMargin) : 480)
    // 只有用户调整宿主窗口或显式选择尺寸档位才改变外框；页签、错误和列表不能驱动高度。
    property real preferredHeight: Design.Theme.dialogHeights[sizeClass] || Design.Theme.dialogHeights[1]
    height: Math.min(preferredHeight, Overlay.overlay ? Math.max(0,Overlay.overlay.height-2*Design.Theme.dialogScreenMargin) : preferredHeight)
    readonly property real maximumBodyHeight: Math.max(0,height - (header ? header.implicitHeight : 0) - (footer && footer.visible ? footer.implicitHeight : 0) - topPadding - bottomPadding - 2*spacing)
    padding: Design.Theme.dialogPadding
    topPadding: 0
    bottomPadding: footer && footer.visible ? 0 : Design.Theme.dialogPadding
    spacing: 0
    font.family: Design.Theme.font
    font.pixelSize: Design.Theme.bodySize
    palette.accent: surfaceTokens.accent
    palette.brightText: surfaceTokens.onAccent
    palette.window: surfaceTokens.panelWindow
    palette.windowText: surfaceTokens.panelWindowText
    palette.text: surfaceTokens.panelText
    palette.buttonText: surfaceTokens.panelButtonText
    palette.base: surfaceTokens.panelBase
    palette.button: surfaceTokens.panelButton
    palette.mid: surfaceTokens.panelMid
    palette.placeholderText: surfaceTokens.panelPlaceholderText
    palette.highlight: surfaceTokens.panelHighlight
    palette.highlightedText: surfaceTokens.panelHighlightedText
    background: Rectangle {
        radius: Design.Theme.dialogRadius; color: panel.palette.window; border.color: panel.palette.mid
        RectangularShadow { anchors.fill: parent; z: -1; radius: Design.Theme.dialogRadius; blur: 32; offset: Qt.vector2d(0,8); color: panel.surfaceTokens.shadow }
    }
    enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Design.Theme.pressDuration; easing.type: Easing.OutCubic } }
    exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: Design.Theme.pressDuration } }
    Overlay.modal: Rectangle { color: panel.surfaceTokens.scrim }
    header: Label {
        text: Design.UiText.get(panel.title); textFormat: Text.PlainText
        // 长标题在窄窗口内换行，不能越过统一的左右内边距。
        wrapMode: Text.Wrap
        maximumLineCount: 2
        elide: Text.ElideRight
        leftPadding: Design.Theme.dialogPadding; rightPadding: Design.Theme.dialogPadding; topPadding: Design.Theme.dialogPadding; bottomPadding: Design.Theme.dialogHeaderGap
        font.pixelSize: Design.Theme.dialogTitleSize; font.weight: Font.DemiBold; color: panel.palette.windowText
    }
    footer: DialogButtonBox {
        visible: count > 0
        alignment: Qt.AlignRight
        spacing: Design.Theme.dialogButtonGap; leftPadding: Design.Theme.dialogPadding; rightPadding: Design.Theme.dialogPadding; topPadding: Design.Theme.dialogFooterPadding; bottomPadding: Design.Theme.dialogFooterPadding
        background: Item {}
        delegate: DialogAction {
            primary: DialogButtonBox.buttonRole === DialogButtonBox.AcceptRole
            quiet: DialogButtonBox.buttonRole === DialogButtonBox.RejectRole
        }
    }
}
