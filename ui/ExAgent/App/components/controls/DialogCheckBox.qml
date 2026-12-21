pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

// 只统一显示与命中尺寸，沿用 CheckBox 的键盘、焦点和勾选语义。
CheckBox {
    id: control
    hoverEnabled: true
    spacing: 9
    leftPadding: 0; rightPadding: 0; topPadding: 5; bottomPadding: 5
    implicitHeight: Math.max(30, contentItem.implicitHeight + topPadding + bottomPadding)
    // 勾号与选中底色始终取同一配色组，窗口失焦时保持辨识度。
    indicator: Rectangle {
        x: control.leftPadding; y: (control.height - height) / 2
        implicitWidth: 17; implicitHeight: 17; radius: 4
        color: control.checked ? control.palette.active.accent : control.palette.base
        border.width: control.visualFocus ? 2 : 1
        border.color: control.visualFocus ? control.palette.highlight : control.checked ? control.palette.active.accent : control.palette.mid
        opacity: control.enabled ? 1 : 0.45
        Design.Icon { anchors.centerIn: parent; width: 13; height: 13; name: "check"; color: Design.Theme.readableForeground(control.palette.active.accent, control.palette.active.brightText, control.palette.active.window); visible: control.checked }
    }
    contentItem: Text {
        text: control.text; textFormat: Text.PlainText; font: control.font
        leftPadding: control.indicator.width + control.spacing
        color: control.enabled ? control.palette.windowText : control.palette.placeholderText
        verticalAlignment: Text.AlignVCenter; wrapMode: Text.Wrap
    }
}
