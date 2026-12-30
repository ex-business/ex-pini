pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id: root
    required property var runtime
    required property var employee
    readonly property string identity: (employee.team || "") + "/" + (employee.id || "")
    property var draft: null
    property string notice: ""
    onIdentityChanged: {
        toggle.checked = false
        draft = null
        notice = ""
    }
    function loadProfile(save) {
        const result = runtime.managerProfile(employee.team, employee.id, save ? draft : {})
        if (result.error) {
            if (!save) draft = null
            notice = result.error
            return
        }
        draft = Object.assign({},result)
        notice = (save ? "已保存 · " : "") + (result.revision ? "修订 " + result.revision : "尚未保存") + " · 不授予项目权限"
    }
    Design.DialogAction {
        id: toggle
        Layout.fillWidth: true
        text: Design.UiText.get(checked ? "收起项目经理配置" : "配置项目经理")
        checkable: true
        onClicked: if (checked) root.loadProfile(false)
    }
    ColumnLayout {
        visible: toggle.checked && !!root.draft
        Layout.fillWidth: true
        ComboBox {
            Layout.fillWidth: true
            Accessible.name: Design.UiText.get("管理模式")
            model: ["辅助","半自主","全自主"]
            currentIndex: root.draft ? root.draft.mode - 1 : -1
            onActivated: index => root.draft.mode = index + 1
        }
        CheckBox {
            text: Design.UiText.get("可选为项目经理")
            checked: !!root.draft && root.draft.state === 1
            onClicked: root.draft.state = checked ? 1 : 2
        }
        Repeater {
            model: [["name","角色名称"],["responsibility","职责"],["style","工作风格"],["rules","统筹规则"],["escalation","上报条件"]]
            delegate: ColumnLayout {
                required property var modelData
                Layout.fillWidth: true
                Design.InterfaceLabel { text:Design.UiText.get(parent.modelData[1]);color:Design.Theme.secondary }
                TextArea {
                    id: field
                    Layout.fillWidth: true
                    Accessible.name: Design.UiText.get(parent.modelData[1])
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.Wrap
                    font.pixelSize: Design.Theme.bodySize
                    text: root.draft ? root.draft[parent.modelData[0]] : ""
                    onTextChanged: if (root.draft && activeFocus) root.draft[parent.modelData[0]] = text
                }
            }
        }
        Design.DialogAction {
            text: Design.UiText.get("保存角色")
            enabled: root.runtime.writable
            onClicked: root.loadProfile(true)
        }
    }
    Design.InterfaceLabel {
        Layout.fillWidth: true
        visible: toggle.checked
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        text: root.notice
    }
    Design.DialogAction {
        visible: toggle.checked
        text: Design.UiText.get("重新读取")
        onClicked: root.loadProfile(false)
    }
}
