pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 用户通过字段、比较方式和目标值编辑，持久化仍使用受限 JSON 条件契约。
ColumnLayout {
    id: root
    required property int kind
    required property string label
    required property string targetName
    property var draft: parse(label)
    signal edited(string value)
    signal finished
    signal removed
    spacing: 8
    function parse(value) {
        try {
            const r = JSON.parse(value);
            if (r && typeof r === "object")
                return r;
        } catch (e) {}
        return {
            field: "score",
            op: 3,
            value: 80
        };
    }
    onLabelChanged: draft = parse(label)
    function update(field, value) {
        const next = Object.assign({}, draft);
        next[field] = value;
        draft = next;
        edited(JSON.stringify(next));
    }
    RowLayout {
        Layout.fillWidth: true
        Label {
            Layout.fillWidth: true
            text: root.targetName
            color: Design.Theme.secondary
            font.pixelSize: Design.Theme.captionSize
            elide: Text.ElideRight
        }
        Design.IconButton {
            iconName: "close"
            iconSize: 16
            tooltip: Design.UiText.get("删除连接")
            onClicked: root.removed()
        }
    }
    Design.DialogCheckBox {
        visible: root.kind === 2
        text: Design.UiText.get("默认分支")
        checked: root.label === "default"
        onClicked: {
            root.edited(checked ? "default" : JSON.stringify(root.draft));
            root.finished();
        }
    }
    Design.DialogInput {
        visible: root.kind === 2 && root.label !== "default"
        Layout.fillWidth: true
        maximumLength: 128
        Accessible.name: Design.UiText.get("判定字段")
        placeholderText: Design.UiText.get("判定字段，例如 score")
        text: root.draft.field
        onTextEdited: root.update("field", text)
        onEditingFinished: root.finished()
    }
    Design.DialogSelect {
        visible: root.kind === 2 && root.label !== "default"
        Layout.fillWidth: true
        model: ["等于", "不等于", "大于等于", "大于", "小于等于", "小于"].map(s => Design.UiText.get(s))
        currentIndex: (root.draft.op || 1) - 1
        Accessible.name: Design.UiText.get("比较方式")
        onActivated: i => {
            root.update("op", i + 1);
            root.finished();
        }
    }
    Design.DialogInput {
        visible: root.kind === 2 && root.label !== "default"
        Layout.fillWidth: true
        maximumLength: 256
        Accessible.name: Design.UiText.get("比较值")
        placeholderText: Design.UiText.get("比较值")
        text: typeof root.draft.value === "string" ? root.draft.value : JSON.stringify(root.draft.value)
        onTextEdited: {
            let value = text;
            try {
                value = JSON.parse(text);
            } catch (e) {}
            root.update("value", value);
        }
        onEditingFinished: root.finished()
    }
    Design.DialogSelect {
        visible: root.kind === 4
        Layout.fillWidth: true
        model: [Design.UiText.get("循环体 body"), Design.UiText.get("完成后 done")]
        currentIndex: root.label === "done" ? 1 : 0
        Accessible.name: Design.UiText.get("循环出口")
        onActivated: i => {
            root.edited(i === 0 ? "body" : "done");
            root.finished();
        }
    }
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: 1
        color: Design.Theme.border
    }
}
