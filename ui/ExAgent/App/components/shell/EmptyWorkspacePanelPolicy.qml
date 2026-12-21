pragma ComponentBehavior: Bound
import QtQuick

// 自动显隐只影响当前显示；显式意图由布局宿主统一保存、继承和恢复。
QtObject {
    objectName: "emptyWorkspacePanelPolicy"
    required property bool hasWorkspace
    required property bool customized
    required property int intent // 0自动、1明确显示、2明确收起。
    readonly property bool suppressed: !hasWorkspace && !customized && intent !== 1
}
