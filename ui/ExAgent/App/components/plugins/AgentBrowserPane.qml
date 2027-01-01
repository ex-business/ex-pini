pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 本机原生插件有独立的安装位置和进程。仅向外发送已知的启动意图，不向脚本插件授予浏览能力。
ScrollView {
    id: pane
    readonly property string title: guide.label("独立插件", "Standalone")
    readonly property var browser: Design.AgentBrowserPlugin
    readonly property bool missing: browser.state === Design.AgentBrowserPlugin.Missing
    readonly property bool running: browser.state === Design.AgentBrowserPlugin.Running
    readonly property bool changing: browser.state === Design.AgentBrowserPlugin.Changing
    signal openRequested()
    contentWidth: availableWidth
    clip: true
    onVisibleChanged: if (visible) Design.AgentBrowserPlugin.refresh()
    ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

    Design.PluginPreviewGuide { id: guide }
    ColumnLayout {
        id: details
        width: pane.availableWidth
        spacing: 14
        RowLayout {
            Layout.topMargin: 14
            Layout.fillWidth: true
            spacing: 12
            Rectangle {
                implicitWidth: 42
                implicitHeight: 42
                radius: 12
                color: Qt.alpha(Design.Theme.accent, 0.09)
                Design.Icon {
                    anchors.centerIn: parent
                    width: 23
                    height: 23
                    name: "globe"
                    color: Design.Theme.accent
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 3
                Design.InterfaceLabel {
                    text: guide.label("Agent 浏览器", "Agent Browser")
                    font.pixelSize: Design.Theme.pageTitleSize
                    font.weight: Font.DemiBold
                }
                Design.InterfaceLabel {
                    text: guide.label("本机应用  ·  临时浏览环境", "Local app  ·  Temporary session")
                    font.pixelSize: Design.Theme.captionSize
                    color: Design.Theme.secondary
                }
            }
            Design.PluginRuntimeStatus { runtimeState: pane.browser.state }
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: guide.label("选中正文或勾选控件，预览后写入空草稿。发送后自动显示可用的建议，每步由你确认。",
                              "Review text or controls before adding to an empty draft. Send it yourself, then confirm each suggested step.")
        }
        RowLayout {
            Design.DialogAction {
                primary: true
                enabled: !pane.changing
                text: pane.missing ? guide.label("重新检查", "Check again")
                    : pane.running ? guide.label("显示窗口", "Show window")
                    : guide.label("启用并打开", "Enable and open")
                onClicked: {
                    if (pane.missing) pane.browser.refresh()
                    else pane.openRequested()
                }
            }
            Design.DialogAction {
                visible: pane.running
                text: guide.label("停用插件", "Disable")
                onClicked: pane.browser.stop()
            }
        }
        Design.InterfaceLabel {
            visible: pane.browser.state === Design.AgentBrowserPlugin.Failed
            text: pane.browser.reason
            textFormat: Text.PlainText
            color: Design.Theme.danger
            Layout.fillWidth: true
            wrapMode: Text.Wrap
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.divider }
        Design.InterfaceLabel {
            text: pane.missing ? guide.label("安装位置", "Install location") : guide.label("操作权限", "Controls")
            font.weight: Font.DemiBold
        }
        Design.InterfaceLabel {
            Layout.fillWidth: true
            text: pane.missing
                ? guide.label("将可信的独立应用安装到下方位置，保持文件名不变，然后点“重新检查”。",
                              "Install the trusted standalone app at this location without renaming it, then check again.")
                : guide.label("每次仅确认一个动作。可随时接管，切换会话或停用时关闭临时窗口。已写入的草稿由原会话保留。",
                              "Confirm one step at a time. Take over at any time. Switching sessions or disabling closes the temporary window. Drafts stay in their original chat.")
            color: Design.Theme.secondary
            wrapMode: Text.Wrap
        }
        TextEdit {
            visible: pane.missing
            Layout.fillWidth: true
            Layout.bottomMargin: 8
            readOnly: true
            selectByMouse: true
            textFormat: TextEdit.PlainText
            text: pane.browser.installPath
            font.family: Design.Theme.monoFont
            font.pixelSize: Design.Theme.captionSize
            color: Design.Theme.secondary
            wrapMode: TextEdit.WrapAnywhere
        }
    }
}
