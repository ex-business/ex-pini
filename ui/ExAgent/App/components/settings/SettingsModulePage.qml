pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ScrollView {
    id: root
    property var sections: []
    signal moduleRequested(int module)
    clip: true
    contentWidth: availableWidth
    ColumnLayout {
        width: root.availableWidth
        spacing: 0
        Repeater {
            model: root.sections
            delegate: Rectangle {
                id: card
                required property var modelData
                Layout.fillWidth: true
                implicitHeight: Math.max(64, body.implicitHeight + 24)
                color: "transparent"
                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Design.Theme.border }
                RowLayout {
                    id: body
                    anchors.fill: parent
                    anchors.topMargin: 12
                    anchors.bottomMargin: 12
                    spacing: 24
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        Design.InterfaceLabel {
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            textFormat: Text.PlainText
                            text: Design.UiText.get(card.modelData.title)
                            font.pixelSize: Design.Theme.bodySize
                            font.weight: Font.Medium
                            color: Design.Theme.text
                        }
                        Design.InterfaceLabel {
                            text: Design.UiText.get(card.modelData.detail)
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            font.pixelSize: Design.Theme.captionSize
                            color: Design.Theme.secondary
                        }
                    }
                    Design.DialogAction {
                        Layout.preferredWidth: Math.max(72, implicitWidth)
                        text: Design.UiText.get("配置")
                        Accessible.name: Design.UiText.get("配置") + " · " + Design.UiText.get(card.modelData.title)
                        enabled: card.modelData.available !== false
                        onClicked: root.moduleRequested(card.modelData.module)
                    }
                }
            }
        }
    }
}
