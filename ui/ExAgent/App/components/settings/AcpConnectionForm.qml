pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
ColumnLayout {
    id: root
    property string error: ""
    readonly property bool hasProgram: !!program.text.trim()
    function reset() { program.clear(); argumentInput.text="[]"; readMode.text="plan"; writeMode.clear(); error="" }
    function value() {
        error=""
        try {
            const args=JSON.parse(argumentInput.text)
            if(!Array.isArray(args) || args.some(value=>typeof value!=="string"))throw new Error()
            return {version:1,program:program.text.trim(),arguments:args,readOnlyMode:readMode.text.trim(),mode:writeMode.text.trim()}
        } catch (_) { error=Design.UiText.get("ACP 参数须为 JSON 字符串数组。"); return null }
    }
    spacing: 10
    Design.DialogInput { id:program; Layout.fillWidth:true; maximumLength:4096; placeholderText:Design.UiText.get("ACP 可执行文件绝对路径"); Accessible.name:placeholderText }
    Design.DialogInput { id:argumentInput; Layout.fillWidth:true; maximumLength:24000; text:"[]"; placeholderText:Design.UiText.get("ACP 参数 JSON 数组，例如 [\"--acp\"]"); Accessible.name:placeholderText }
    Design.DialogInput { id:readMode; Layout.fillWidth:true; maximumLength:128; text:"plan"; placeholderText:Design.UiText.get("只读模式 ID，须由 Agent 声明"); Accessible.name:placeholderText }
    Design.DialogInput { id:writeMode; Layout.fillWidth:true; maximumLength:128; placeholderText:Design.UiText.get("写入模式 ID，留空使用 Agent 默认"); Accessible.name:placeholderText }
    Label { Layout.fillWidth:true;wrapMode:Text.Wrap;color:Design.Theme.secondary;text:Design.UiText.get("先在该 CLI 完成登录。这里只保存连接参数，请勿填入密钥；每次工具申请单独审批，模式不是系统沙箱。") }
    Label { visible:!!root.error;Layout.fillWidth:true;wrapMode:Text.Wrap;color:Design.Theme.warning;text:root.error }
}
