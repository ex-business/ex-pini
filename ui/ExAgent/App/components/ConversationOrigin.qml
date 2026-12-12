pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 只记来路与目标标识。返回时重新读取授权，不缓存消息或跨项目复用身份。
QtObject {
    id: origin
    required property string session
    property var source: null
    readonly property bool available: !!session && source?.target === session
    readonly property string label: !available ? Design.UiText.get("返回项目工作台")
        : source.member ? Design.UiText.format("返回 %1", [source.name])
        : Design.UiText.get("返回需求与计划")
    onSessionChanged: if (source && source.target !== session) clear()
    function clear() { source = null }
    function remember(from) {
        if (session && from) source = Object.assign({}, from, {target: session})
    }
}
