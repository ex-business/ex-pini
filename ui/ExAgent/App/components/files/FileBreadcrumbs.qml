pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.App as Design

// 路径组件只发送定位意图，目录和当前文件都可点击。
Flickable {
    id: root
    property var parts: []
    property bool hasFile: false
    signal directoryRequested(int index, var anchor)
    implicitHeight: 34
    clip: true; contentWidth: trail.implicitWidth; contentHeight: height
    flickableDirection: Flickable.HorizontalFlick
    boundsBehavior: Flickable.StopAtBounds
    // 文件切换和缩窄后优先显示路径尾部，仍可横向滚回父目录。
    function showCurrentFile() { if (hasFile) contentX = Math.max(0, contentWidth - width) }
    onPartsChanged: Qt.callLater(showCurrentFile)
    onWidthChanged: Qt.callLater(showCurrentFile)
    Row {
        id: trail; height: root.height; spacing: 2
        Repeater {
            model: root.parts
            delegate: Row {
                id: segment
                required property int index
                required property string modelData
                readonly property bool currentFile: root.hasFile && index === root.parts.length - 1
                height: root.height; spacing: 2
                Design.Icon { visible: segment.index > 0; anchors.verticalCenter: parent.verticalCenter; name: "right"; width: 11; height: 11; color: Design.Theme.muted }
                Button {
                    id: crumb
                    height: root.height; text: segment.modelData
                    hoverEnabled: true
                    Accessible.name: Design.UiText.get(segment.currentFile ? "当前文件" : "浏览路径") + " " + text
                    onClicked: root.directoryRequested(segment.index, crumb)
                    contentItem: Text { text: crumb.text; textFormat: Text.PlainText; color: segment.currentFile ? Design.Theme.text : Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize; font.weight: segment.currentFile ? Font.DemiBold : Font.Normal; verticalAlignment: Text.AlignVCenter }
                    background: Rectangle { radius: Design.Theme.controlRadius; color: crumb.enabled && (crumb.hovered || crumb.visualFocus) ? Design.Theme.hover : "transparent" }
                }
            }
        }
    }
}
