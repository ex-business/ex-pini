pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

ColumnLayout {
    id: root
    spacing: 12
    Label { text: Design.UiText.get("设计参数"); font.weight: Font.DemiBold }
    Label {
        Layout.fillWidth: true
        text: Design.UiText.get("全局生效并自动保存；字号仅影响已接入公共字号的控件。源码与终端字体由各自设置管理。")
        color: Design.Theme.secondary; wrapMode: Text.Wrap
    }
    Repeater {
        model: [
            {key:"bodySize", title:"界面字号", min:12, max:20, unit:"px"},
            {key:"controlHeight", title:"控件高度", min:28, max:44, unit:"px"},
            {key:"controlRadius", title:"控件圆角", min:4, max:32, unit:"px"},
            {key:"pressDuration", title:"点击动画", min:0, max:400, unit:"ms"},
            {key:"disclosureDuration", title:"展开动画", min:0, max:400, unit:"ms"}
        ]
        delegate: ColumnLayout {
            id: row
            required property var modelData
            Layout.fillWidth: true
            RowLayout {
                Layout.fillWidth: true
                Label { Layout.fillWidth: true; text: Design.UiText.get(row.modelData.title) }
                Label { text: AppearanceRegistry.metrics[row.modelData.key] + " " + row.modelData.unit; color: Design.Theme.secondary }
            }
            Slider {
                Layout.fillWidth: true
                from: row.modelData.min; to: row.modelData.max; stepSize: 1
                value: AppearanceRegistry.metrics[row.modelData.key]
                Accessible.name: Design.UiText.get(row.modelData.title)
                // 松手才发布排版参数，避免拖动时持续触发整个工作台重排。
                onPressedChanged: if (!pressed) AppearanceRegistry.setMetric(row.modelData.key, Math.round(value))
                Keys.onReleased: event => {
                    if (event.key === Qt.Key_Left || event.key === Qt.Key_Right || event.key === Qt.Key_Home || event.key === Qt.Key_End)
                        AppearanceRegistry.setMetric(row.modelData.key, Math.round(value))
                }
            }
        }
    }
    Label { Layout.fillWidth: true; visible: AppearanceRegistry.configurationError.length > 0; text: Design.UiText.get(AppearanceRegistry.configurationError); color: Design.Theme.warning; wrapMode: Text.Wrap; textFormat: Text.PlainText }
    Design.DialogAction { text: Design.UiText.get("恢复主题默认尺寸与时长"); onClicked: AppearanceRegistry.resetMetrics() }
}
