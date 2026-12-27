pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
Rectangle {
    id: column
    required property string heading
    required property var records
    property var ids: []
    property real minimumHeight: 220
    signal taskRequested(var record)
    onRecordsChanged: {const next=records.map(r => r.id);if(JSON.stringify(next)!==JSON.stringify(ids))ids=next}
    implicitHeight:Math.max(minimumHeight,body.implicitHeight+24)
    color:"transparent"
    ColumnLayout {
        id:body;x:10;y:12;width:parent.width-20;spacing:10
        RowLayout {
            Layout.fillWidth:true
            Design.InterfaceLabel {Layout.fillWidth:true;text:Design.UiText.get(column.heading);color:Design.Theme.text;font.weight:Font.Medium;font.pixelSize:Design.Theme.bodySize}
            Design.InterfaceLabel {text:column.ids.length;color:Design.Theme.muted;font.pixelSize:Design.Theme.captionSize}
        }
        Rectangle {Layout.fillWidth:true;implicitHeight:1;color:Design.Theme.border}
        Repeater {
            model:column.ids
            delegate: Design.VersionTaskCard {
                required property string modelData
                Layout.fillWidth:true
                record:column.records.find(r => r.id===modelData) || ({})
                onClicked:column.taskRequested(record)
            }
        }
        Design.InterfaceLabel {visible:!column.ids.length;Layout.fillWidth:true;horizontalAlignment:Text.AlignHCenter;topPadding:20;text:"—";color:Design.Theme.muted}
    }
}
