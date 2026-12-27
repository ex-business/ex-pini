pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ExAgent.App as Design

Item {
    id: chrome
    property string title: "图片"
    property string subtitle: ""
    property real zoomScale: 1
    property bool canSave: false
    signal closeRequested()
    signal saveRequested()
    signal zoomRequested(real factor)
    signal fitRequested()
    signal originalRequested()
    RowLayout {
        anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right
        anchors.margins: 18; spacing: 10
        ColumnLayout {
            Layout.fillWidth: true; spacing: 3
            Text { Layout.fillWidth: true; text: chrome.title; elide: Text.ElideMiddle; color: Design.Theme.mediaTokens.text; font.pixelSize: Design.Theme.bodySize }
            Text { text: chrome.subtitle; color: Design.Theme.mediaTokens.secondary; font.pixelSize: Design.Theme.compactSize }
        }
        Design.MediaToolButton { iconName: "download"; tooltip: "保存原始图片"; enabled: chrome.canSave; onClicked: chrome.saveRequested() }
        Design.MediaToolButton { iconName: "close"; tooltip: "关闭图片查看器"; onClicked: chrome.closeRequested() }
    }
    Rectangle {
        anchors.bottom: parent.bottom; anchors.bottomMargin: 15; anchors.horizontalCenter: parent.horizontalCenter
        width: zoomRow.implicitWidth + 12; height: 44; radius: 22; color: Design.Theme.mediaTokens.surface; border.color: Design.Theme.mediaTokens.border
        RowLayout {
            id: zoomRow
            anchors.centerIn: parent; spacing: 3
            Design.MediaToolButton { iconName: "minus"; tooltip: "缩小图片"; onClicked: chrome.zoomRequested(1 / 1.25) }
            Text { text: Math.round(chrome.zoomScale * 100) + "%"; color: Design.Theme.mediaTokens.text; font.pixelSize: Design.Theme.captionSize; Layout.minimumWidth: 48; horizontalAlignment: Text.AlignHCenter }
            Design.MediaToolButton { iconName: "plus"; tooltip: "放大图片"; onClicked: chrome.zoomRequested(1.25) }
            Rectangle { implicitWidth: 1; implicitHeight: 18; color: Design.Theme.mediaTokens.border; Layout.leftMargin: 5; Layout.rightMargin: 5 }
            Design.MediaToolButton { iconName: "fit"; tooltip: "适应窗口"; onClicked: chrome.fitRequested() }
            Design.MediaToolButton { iconName: "original"; tooltip: "原始尺寸"; onClicked: chrome.originalRequested() }
        }
    }
}
