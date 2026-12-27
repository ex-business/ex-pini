pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs as Dialogs
import ExAgent.Chat
import ExAgent.App as Design

Design.WorkbenchDialog {
    id: panel
    required property var runtime
    // 复用 Dialog.applied，重复声明会与 Qt 原生信号冲突。
    title: Design.UiText.get("Skill 中心")
    modal: true
    focus: true
    anchors.centerIn: Overlay.overlay
    sizeClass: Design.WorkbenchDialog.Wide
    readonly property bool narrow: availableWidth < 640
    readonly property bool inheritedOnly: !!view.inherited && !view.direct
    property bool editing: false
    property var view: ({})
    property string error: ""
    property string notice: ""
    property int scope: 1
    readonly property var sources: ["", "内置", "工作区", "本地", "第三方", "自定义"]
    readonly property var scopes: ["团队公共", "职位", "员工个人", "项目专属", "流程节点"]
    readonly property var items: (view.items || []).map(row => ({id:row.id, name:row.id+"  ·  "+Design.UiText.get(sources[row.source])}))
    readonly property var targets: view.targets || []
    function refresh(skill = "", target = "") {
        notice = ""
        const next = runtime.skillCenter({operation:0,scope:scope,skill:skill,target:target})
        error = next.error || ""
        view = error ? ({}) : next
    }
    function applyChange() {
        // 只提交当次预览的对象、摘要和修订号，失败后保留输入供用户核对。
        const id = editing ? identifier.text.trim() : view.skill
        const saved = runtime.skillCenter({operation:editing ? 1 : (view.direct ? 3 : 2),
            confirm:true,scope:scope,target:view.target || "",skill:id,revision:view.revision,
            recordRevision:view.recordRevision,digest:view.digest || "",
            source:source.currentIndex+3,text:editing ? body.text : ""})
        if (!saved.saved) { error = saved.error || Design.UiText.get("保存失败"); return }
        const status = editing ? "已安装，请选择分配范围" : (view.direct ? "已移除直接分配" : "已分配")
        const target = view.target
        if (editing) { editing=false; identifier.clear(); body.clear() }
        refresh(id,target)
        if (!error) notice=Design.UiText.get(status)
        applied()
    }
    Dialogs.FileDialog {
        id: picker
        nameFilters:["SKILL.md (SKILL.md skill.md)"]
        onAccepted: {
            const preview = SkillImport.preview(selectedFile)
            panel.error = preview.error || ""
            if (!panel.error) { identifier.text = preview.id; body.text = preview.text }
        }
    }
    onOpened: refresh()
    contentItem: ColumnLayout {
        spacing:12
        RowLayout {
            Design.DialogAction {text:Design.UiText.get("已安装");quiet:panel.editing;onClicked:panel.editing=false}
            Design.DialogAction {text:Design.UiText.get("导入 / 自定义");quiet:!panel.editing;onClicked:panel.editing=true}
            Item {Layout.fillWidth:true}
            Design.DialogAction {text:Design.UiText.get("刷新");quiet:true;onClicked:panel.refresh(panel.view.skill || "", panel.view.target || "")}
        }
        Design.DialogSelect {
            visible:!panel.editing && panel.narrow
            Layout.fillWidth:true
            model:panel.items;textRole:"name"
            currentIndex:panel.items.findIndex(item=>item.id===panel.view.skill)
            onActivated:i=>panel.refresh(panel.items[i].id,panel.view.target)
        }
        RowLayout {
            visible:!panel.editing
            Layout.fillWidth:true;Layout.fillHeight:true;spacing:18
            ListView {
                visible:!panel.narrow
                Layout.preferredWidth:214;Layout.fillHeight:true;clip:true;spacing:4
                model:panel.items
                ScrollBar.vertical:ScrollBar {}
                delegate: ItemDelegate {
                    id: skillRow
                    required property var modelData
                    Accessible.role: Accessible.Button
                    Accessible.name: modelData.name
                    Accessible.onPressAction: clicked()
                    hoverEnabled: true
                    ToolTip.visible: hovered
                    ToolTip.delay: 450
                    ToolTip.text: modelData.name
                    width:ListView.view.width;height:38
                    highlighted:modelData.id===panel.view.skill
                    background:Rectangle {radius:4;color:(skillRow.highlighted || skillRow.hovered || skillRow.visualFocus) ? Design.Theme.accent : "transparent";opacity:0.12}
                    contentItem:Design.InterfaceLabel {Accessible.ignored:true;text:skillRow.modelData.name;elide:Text.ElideRight;color:skillRow.highlighted?Design.Theme.accent:Design.Theme.text}
                    onClicked:panel.refresh(modelData.id,panel.view.target)
                }
            }
            ColumnLayout {
                Layout.fillWidth:true;Layout.fillHeight:true;spacing:10
                Design.InterfaceLabel {
                    Layout.fillWidth:true;elide:Text.ElideRight;font.pixelSize:Design.Theme.pageTitleSize;font.weight:Font.Medium
                    text:panel.view.skill ? panel.view.skill+"   ·   v"+panel.view.version : ""
                }
                ScrollView {
                    Layout.fillWidth:true;Layout.fillHeight:true;clip:true
                    TextArea {readOnly:true;selectByMouse:true;wrapMode:TextEdit.Wrap;textFormat:TextEdit.PlainText
                        text:panel.view.text || "";color:Design.Theme.text;background:null;font.pixelSize:Design.Theme.bodySize}
                }
                Design.InterfaceLabel {
                    visible: panel.scope === 5
                    Layout.fillWidth: true
                    wrapMode: Text.WrapAnywhere
                    textFormat: Text.PlainText
                    color: Design.Theme.secondary
                    text: {
                        const rows = (panel.view.skillSources || []).map(s =>
                            [s.scope, "v"+s.version, s.mode === 2 ? "可选" : "必需", s.reason ||
                                (s.duplicate ? "合并同一引用" : ""), s.digest].filter(Boolean).join(" · "))
                        if (!rows.length) rows.push(panel.view.suggested ? "候选技能，尚未绑定此版本" : "当前节点未配置此技能")
                        if (panel.view.inherited) rows.push("继承配置随发布版固定。如需变更，请从此版建立新草稿。")
                        if (panel.view.diagnostic) rows.push(panel.view.diagnostic)
                        return rows.join("\n")
                    }
                }
                Design.InterfaceLabel {text:Design.UiText.get("分配范围");color:Design.Theme.secondary}
                GridLayout {
                    Layout.fillWidth:true;columns:panel.narrow ? 1 : 2
                    Design.DialogSelect {
                        Layout.preferredWidth:144;Layout.fillWidth:panel.narrow
                        model:panel.scopes.map(s=>Design.UiText.get(s));currentIndex:panel.scope-1
                        onActivated:i=>{panel.scope=i+1;panel.refresh(panel.view.skill)}
                    }
                    Design.DialogSelect {
                        Layout.fillWidth:true;Layout.minimumWidth:0;Layout.preferredWidth:220
                        enabled:panel.targets.length>0;model:panel.targets;textRole:"name"
                        currentIndex:panel.targets.findIndex(item=>item.id===panel.view.target)
                        onActivated:i=>panel.refresh(panel.view.skill,panel.targets[i].id)
                    }
                }
                Design.InterfaceLabel {
                    Layout.fillWidth:true;wrapMode:Text.Wrap;color:Design.Theme.secondary
                    text:Design.UiText.get(!panel.targets.length ? "暂无可分配对象，请先配置团队或发布流程。" :
                        "仅影响后续任务，不增加权限。工作区同名技能内容不一致时将停止派发。")
                }
            }
        }
        ColumnLayout {
            visible:panel.editing;Layout.fillWidth:true;Layout.fillHeight:true;spacing:12
            RowLayout {
                Design.DialogSelect {id:source;Layout.fillWidth:true;model:panel.sources.slice(3).map(s=>Design.UiText.get(s))}
                Design.DialogAction {text:Design.UiText.get("选择 SKILL.md");onClicked:picker.open()}
            }
            Design.DialogInput {id:identifier;Layout.fillWidth:true;placeholderText:Design.UiText.get("技能标识，例如 web-design")}
            ScrollView {
                Layout.fillWidth:true;Layout.fillHeight:true;clip:true
                TextArea {id:body;wrapMode:TextEdit.Wrap;textFormat:TextEdit.PlainText;selectByMouse:true
                    placeholderText:Design.UiText.get("粘贴 SKILL.md 正文或编写自定义指令");color:Design.Theme.text}
            }
            Design.InterfaceLabel {Layout.fillWidth:true;wrapMode:Text.Wrap;color:Design.Theme.secondary
                text:Design.UiText.get("请先核对来源及内容。仅保存文本，不运行脚本。")}
        }
        RowLayout {
            Layout.fillWidth:true
            Design.InterfaceLabel {
                Layout.fillWidth:true;wrapMode:Text.Wrap;color:panel.error ? Design.Theme.warning : Design.Theme.secondary
                text:panel.error || (!panel.runtime.writable ? Design.UiText.get("当前为只读，无法修改配置。") : panel.notice)
            }
            Design.DialogAction {text:Design.UiText.get("关闭");quiet:true;onClicked:panel.close()}
            Design.DialogAction {
                primary:true
                text:Design.UiText.get(panel.editing ? "确认安装" : (panel.inheritedOnly ? "版本已继承" : panel.view.direct ? "移除直接分配" : "确认分配"))
                enabled:panel.runtime.writable && !!panel.view.skill && (panel.editing ?
                    !!identifier.text.trim() && !!body.text.trim() : !!panel.view.target && !panel.inheritedOnly)
                onClicked:panel.applyChange()
            }
        }
    }
}
