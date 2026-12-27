pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ExAgent.App as Design

// 冲突提示优先显示；一旦解决，仍可从本轮分工回到组合版本。
ColumnLayout {
    id: root
    signal openRequested(string task)
    signal retryRequested(string dispatch)
    required property var trees
    readonly property var writers: trees || []
    readonly property var conflicts: writers.filter(t => t.state === 3)
    readonly property var newest: writers.filter(t => t.state === 2).sort((a,b) => b.stamp - a.stamp)[0]
    visible: writers.length > 0
    spacing: 4
    RowLayout {
        Layout.fillWidth: true
        spacing: 8
        Design.InterfaceLabel {
            text: Design.UiText.get("独立工作树") + "  " + root.writers.length
            font.pixelSize: Design.Theme.captionSize
            color: Design.Theme.secondary
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            elide: Text.ElideRight
            font.pixelSize: Design.Theme.captionSize
            color: Design.Theme.accent
            text: root.conflicts.length ? Design.UiText.get("汇总冲突") :
                root.newest ? Design.UiText.get(root.writers.some(t => t.state !== 2) ? "部分汇总" : "已汇总") + " · " + root.newest.commit.slice(0,7) :
                Design.UiText.get("尚未汇总")
        }
        Design.DialogAction {
            visible: !!root.newest
            quiet: true
            text: Design.UiText.get("查看汇总目录")
            onClicked: root.openRequested(root.newest.task)
        }
    }
    Repeater {
        model: root.writers.filter(t => t.state === 3 || t.retry)
        RowLayout {
            id: issue
            required property var modelData
            Layout.fillWidth: true
            Design.InterfaceLabel {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: issue.modelData.title
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.pixelSize: Design.Theme.captionSize
                color: Design.Theme.secondary
            }
            Design.DialogAction {
                quiet: true
                text: Design.UiText.get(issue.modelData.retry ? "原目录重试" : "查看冲突目录")
                onClicked: {
                    if (issue.modelData.retry) root.retryRequested(issue.modelData.retry)
                    else root.openRequested(issue.modelData.task)
                }
            }
        }
    }
}
