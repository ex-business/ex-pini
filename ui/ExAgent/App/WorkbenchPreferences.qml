pragma Singleton
import QtQuick
import QtCore

// 仅控制工作台展示；不删除样本，不扩大任何后台执行权限。
Settings {
    category: "Workbench"
    // 玻璃外观独立于任务和会话。减少动态效果继续服从应用统一设置。
    property int glassFill: 62
    property int glassBlur: 24
    property bool solidPanels: false
    property int developerMode: 0 // 0关闭、1开启；默认不展示诊断与样例。
}
