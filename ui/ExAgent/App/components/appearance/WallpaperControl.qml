pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

RowLayout {
    id: field
    required property string label
    required property int minimum
    required property int maximum
    required property int current
    property string suffix: ""
    signal edited(int number)
    readonly property int preview: slider.pressed ? Math.round(slider.value) : current
    Design.InterfaceLabel {
        text: field.label
        Layout.preferredWidth: Math.max(68, implicitWidth)
    }
    Slider {
        id: slider
        Layout.fillWidth: true
        Layout.minimumWidth: 32
        from: field.minimum
        to: field.maximum
        stepSize: 1
        value: field.current
        Accessible.name: field.label
        // 拖动期间只刷新预览，松手或键盘调节后保存。
        onPressedChanged: if (!pressed && Math.round(value) !== field.current) field.edited(Math.round(value))
        onMoved: if (!pressed && Math.round(value) !== field.current) field.edited(Math.round(value))
    }
    Design.InterfaceLabel {
        Layout.preferredWidth: 50
        horizontalAlignment: Text.AlignRight
        text: field.preview + field.suffix
    }
}
