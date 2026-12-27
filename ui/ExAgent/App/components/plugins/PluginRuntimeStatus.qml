pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design
Label {
    property int runtimeState: 0
    property int activeTasks: 0
    text: Design.UiText.get(["未装配", "可用", "运行中", "已停用", "异常", "忙碌"][runtimeState] || "未知")
          + (activeTasks > 0 ? " · "+Design.UiText.format("活动任务 %1", [activeTasks]) : "")
    textFormat: Text.PlainText
    color: runtimeState === 4 ? Design.Theme.danger : runtimeState === 2 ? Design.Theme.accent : Design.Theme.secondary
    font.pixelSize: Design.Theme.captionSize
}
