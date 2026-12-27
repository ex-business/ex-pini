pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 只读摘要按需加载，运行心跳不反复扫描项目目录。
ColumnLayout {
    id: root
    required property var runtime
    required property string projectId
    signal editRequested()
    property var summary: ({})
    readonly property var binding: summary.binding || ({})
    readonly property var team: (summary.teams||[]).find(t=>t.id===binding.team)
    readonly property var route: (binding.routes||[]).find(r=>r.intent===0)
    readonly property var templateEntry: (summary.templates||[]).find(t=>t.id===route?.id)
    spacing:4
    function refresh(){
        summary=visible && projectId && runtime ? runtime.projectRouting(projectId) : ({})
    }
    onProjectIdChanged:Qt.callLater(refresh)
    onVisibleChanged:Qt.callLater(refresh)
    Component.onCompleted:Qt.callLater(refresh)
    Connections {target:root.runtime;function onProjectRoutesChanged(){root.refresh()}}
    Design.DialogAction {
        Layout.fillWidth:true
        text:Design.UiText.get("项目团队与流程")
        quiet:true
        onClicked:root.editRequested()
    }
    Design.InterfaceLabel {
        visible:!!root.team
        Layout.fillWidth:true
        textFormat:Text.PlainText
        wrapMode:Text.Wrap
        color:Design.Theme.secondary
        font.pixelSize:Design.Theme.captionSize
        text:[root.team?.name,root.templateEntry?root.templateEntry.name+" · v"+root.route.version:"",root.templateEntry?.latest>root.route?.version?Design.UiText.get("有新版本"):""].filter(Boolean).join("  /  ")
    }
}
