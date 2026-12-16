pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

ComboBox {
    id: select
    // 翻译只影响显示文本，保持模型索引和未保存的选择。
    property bool translateOptions: false
    property color captionColor: palette.active.text
    property real popupWidth: width
    Accessible.name: translateOptions ? Design.UiText.get(displayText) : displayText
    // macOS 自绘下拉框需要显式提供按下动作，只展开选项，不直接改值。
    Accessible.onPressAction: {
        if (!select.enabled || !select.visible || !select.count) return
        if (select.popup.visible) select.popup.close()
        else {
            select.forceActiveFocus(Qt.OtherFocusReason)
            select.popup.open()
        }
    }
    // 自绘下拉项不跟随系统失焦配色，保持四套主题中的选中态可辨认。
    readonly property color selectionSurface: Qt.tint(palette.active.window, Qt.rgba(palette.active.highlight.r, palette.active.highlight.g, palette.active.highlight.b, 0.14))
    readonly property color selectionText: Design.Theme.readableForeground(selectionSurface, palette.active.highlight, palette.active.windowText)
    implicitHeight: Design.Theme.controlHeight
    leftPadding: 11
    rightPadding: 32
    // 非编辑项从名称开头展示，省略只作用于绘制，保留完整值供选择和辅助功能读取。
    ToolTip.visible: !editable && hovered && !popup.visible && caption.truncated
    ToolTip.delay: 450
    ToolTip.text: "<span>" + caption.text.replace(/&/g, "&amp;").replace(/</g, "&lt;") + "</span>"
    contentItem: TextField {
        id: field
        padding: 0; background: null
        enabled: select.editable; readOnly: select.down
        selectByMouse: select.selectTextByMouse; validator: select.validator
        inputMethodHints: select.inputMethodHints
        text: select.editable ? select.editText : select.translateOptions ? Design.UiText.get(select.displayText) : select.displayText; font: select.font
        color: select.editable ? valueColor : "transparent"
        readonly property color valueColor: select.enabled ? select.captionColor : select.palette.active.placeholderText
        verticalAlignment: Text.AlignVCenter
        Text {
            id: caption
            anchors.fill: parent
            visible: !select.editable
            text: visible ? field.text : ""
            font: field.font
            color: field.valueColor
            textFormat: Text.PlainText
            elide: Text.ElideRight
            verticalAlignment: Text.AlignVCenter
            Accessible.ignored: true
        }
    }
    indicator: Design.Icon {
        name: "down"; color: select.palette.active.placeholderText
        width: 14; height: 14; x: select.width - width - 11; y: (select.height - height) / 2
    }
    background: Rectangle {
        radius: Design.Theme.controlRadius; color: select.palette.active.base
        border.color: select.visualFocus || select.popup.visible ? select.palette.active.highlight : select.palette.active.mid
    }
    popup: Popup {
        y: select.height + 4; width: select.popupWidth; padding: 4
        implicitHeight: Math.min(contentView.contentHeight + 8, 200)
        background: Rectangle { radius: Design.Theme.controlRadius; color: select.palette.active.window; border.color: select.palette.active.mid }
        contentItem: ListView {
            id: contentView
            clip: true; model: select.popup.visible ? select.delegateModel : null
            currentIndex: select.highlightedIndex
            ScrollIndicator.vertical: ScrollIndicator {}
        }
    }
    delegate: ItemDelegate {
        id: option
        // 复用标准点击路径，让 ComboBox 统一处理选中、关闭及 activated 信号。
        Accessible.role: Accessible.Button
        Accessible.name: option.text
        Accessible.selectable: true
        Accessible.selected: select.currentIndex === option.index
        Accessible.onPressAction: if (select.popup.visible && option.enabled && option.visible) option.click()
        required property int index
        width: select.popupWidth - 8; height: Math.max(30, Design.Theme.controlHeight - 4)
        text: select.translateOptions ? Design.UiText.get(select.textAt(index)) : select.textAt(index); highlighted: select.highlightedIndex === index
        contentItem: Text {
            Accessible.ignored: true
            text: option.text; textFormat: Text.PlainText; font: select.font
            color: option.highlighted ? select.selectionText : select.palette.active.text; elide: Text.ElideRight; verticalAlignment: Text.AlignVCenter
        }
        background: Rectangle { radius: 4; color: option.highlighted ? select.selectionSurface : "transparent" }
    }
}
