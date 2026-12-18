pragma Singleton
import QtQuick
import ExAgent.Chat
QtObject {
    id: preferences
    signal displayChangeStarting()
    property string projectId: ""
    property Connections notifications: Connections {
        target: ChatConfiguration
        function onChanging() { preferences.displayChangeStarting() }
    }
    onProjectIdChanged: displayChangeStarting()
    readonly property var current: { const revision=ChatConfiguration.revision; return ChatConfiguration.snapshot(projectId).effective }
    readonly property int textWidth: current.textWidth
    readonly property int linePercent: current.linePercent
    readonly property int foldMode: current.foldMode
    readonly property int followMode: current.followMode
    function save(key,value) {
        const snapshot=ChatConfiguration.snapshot("")
        snapshot.global[key]=value
        return ChatConfiguration.apply(1,"",snapshot.global,snapshot.revision)
    }
    function setWidth(value) { save("textWidth",Math.round(Math.max(480,Math.min(1100,value)))) }
    function setSpacing(value) { save("linePercent",Math.round(Math.max(120,Math.min(200,value)))) }
    function setFold(value) { if ([1,2].includes(value)) save("foldMode",value) }
    function setFollow(value) { if ([1,2].includes(value)) save("followMode",value) }
    function reset() {
        const snapshot = ChatConfiguration.snapshot("")
        ChatConfiguration.apply(1, "", snapshot.defaults, snapshot.revision)
    }
}
