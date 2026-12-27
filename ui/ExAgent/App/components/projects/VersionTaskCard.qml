pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
// 卡片只保留任务、员工、状态；详情和审批始终由宿主真实记录提供。
AbstractButton {
    id: card
    required property var record
    // 所在列已说明阶段，卡片不重复展示后台拼接的阶段后缀。
    readonly property string displayTitle: {
        const title=record.title || ""
        const suffix=record.phase===4?" · 开发实现":record.phase===5?" · 测试验证":""
        return suffix && title.endsWith(suffix)?title.slice(0,-suffix.length):title
    }
    hoverEnabled: true
    implicitHeight: body.implicitHeight+24
    Accessible.name: (record.title || "")+" · "+(record.employee || "")+" · "+Design.UiText.get(record.status || "")
    contentItem: ColumnLayout {
        id: body;spacing:8
        Design.InterfaceLabel {Layout.fillWidth:true;text:card.record.gate?Design.UiText.get(card.record.title || ""):card.displayTitle;textFormat:Text.PlainText;wrapMode:Text.Wrap;maximumLineCount:2;elide:Text.ElideRight;font.weight:Font.Medium;font.pixelSize:Design.Theme.bodySize;color:Design.Theme.text}
        Design.InterfaceLabel {Layout.fillWidth:true;text:card.record.employee || Design.UiText.get("未分配");textFormat:Text.PlainText;elide:Text.ElideRight;color:Design.Theme.secondary;font.pixelSize:Design.Theme.captionSize}
        RowLayout {
            spacing:6
            Rectangle {
                id: activity;implicitWidth:5;implicitHeight:5;radius:3;color:card.record.attention?Design.Theme.warning:Design.Theme.accent
                visible:card.record.running===1 || card.record.attention===1
                SequentialAnimation on opacity {
                    running:activity.visible && card.visible && card.record.running===1 && Design.Theme.motionEnabled;loops:Animation.Infinite
                    NumberAnimation {from:.4;to:1;duration:700}
                    NumberAnimation {from:1;to:.4;duration:700}
                }
            }
            Design.InterfaceLabel {Layout.fillWidth:true;text:Design.UiText.get(card.record.status || "");textFormat:Text.PlainText;wrapMode:Text.Wrap;color:card.record.failed?Design.Theme.danger:card.record.attention?Design.Theme.warning:Design.Theme.secondary;font.pixelSize:Design.Theme.captionSize}
        }
    }
    padding:12
    background: Rectangle {
        radius:Design.Theme.controlRadius;color:card.hovered?Design.Theme.hover:Design.Theme.background
        border.color:card.visualFocus?Design.Theme.accent:card.record.failed?Design.Theme.danger:card.record.attention?Design.Theme.warning:Design.Theme.border
        Behavior on border.color {ColorAnimation {duration:Design.Theme.pressDuration}}
    }
}
