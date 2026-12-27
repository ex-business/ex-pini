pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

ColumnLayout {
    id: health
    required property var runtime
    required property var flow
    property bool expanded: false
    property string failure: ""
    property int pulse: 0
    readonly property int mode: flow.recovery?.mode || 0
    readonly property var metrics: {
        const tick = pulse
        return visible && flow.id ? runtime.requirementMetrics(flow.id) : {}
    }
    readonly property var notices: ["", "等待人工审批", "连续重复操作", "疑似循环操作", "长时间未见新消息", "结果待核对"]
    readonly property var faults: ["", "执行失败", "执行中断", "结果待核对", "前置条件不满足", "需要返工", "结果格式异常", "验证证据不足"]
    readonly property string identity: flow.id || ""
    onIdentityChanged: { expanded = false; failure = ""; recovery.close(); migration.close() }
    spacing: 6
    function usage(row) {
        if (!row.runs) return Design.UiText.get("暂无用量")
        if (row.missing === row.runs) return Design.UiText.get("用量未上报")
        return row.tokens + " tokens" + (row.missing ? " · " + row.missing + " " + Design.UiText.get("次未上报") : "")
    }
    // 只轮询可见的在途任务，静态历史随账本修订刷新。
    Timer {
        running: health.visible && health.metrics.active > 0
        interval: 10000
        repeat: true
        onTriggered: health.pulse++
    }
    Design.ConversationRelatedItem {
        Layout.fillWidth: true
        text: Design.UiText.get("执行与用量") + (health.metrics.alerts ? " · " + health.metrics.alerts : "")
        caption: health.usage(health.metrics) + " · " + Design.UiText.get(health.expanded ? "收起" : "展开")
        onClicked: health.expanded = !health.expanded
    }
    Label {
        Layout.fillWidth: true
        visible: !!text
        textFormat: Text.PlainText
        // 阻塞原因来自当前需求，恢复操作前先说明具体缺口，避免盲目重试。
        text: health.failure || [health.flow.state === 5 && health.flow.detail ? Design.UiText.get(health.flow.detail) : "",
            Design.UiText.get(["", "保留已完成步骤，恢复不计入返工。",
            "请先核对原执行，结果未知时不会重发。", "已达恢复上限，请核对执行环境。", "请等待在途任务结束。"][health.mode] || "")].filter(Boolean).join("\n")
        wrapMode: Text.Wrap
        color: Design.Theme.warning
        font.pixelSize: Design.Theme.captionSize
    }
    Design.DialogAction {
        enabled: health.runtime.writable
        visible: health.mode === 1
        text: Design.UiText.get("从断点继续") + " · " + (health.flow.recovery?.steps?.length || 0)
        onClicked: recovery.open()
    }
    Design.DialogAction {
        visible: !!health.flow.acceptanceReady && health.flow.state === 1 && health.flow.stages?.[3]?.evidencePolicy === 1
        enabled: health.runtime.writable
        text: Design.UiText.get("复核交付文件并标记失效报告")
        onClicked: health.failure = health.runtime.requirementFlowAction(health.identity, 10) ? "" : Design.UiText.error(health.runtime.error)
    }
    Design.DialogAction {
        visible: !!health.flow.canUpgrade
        enabled: health.runtime.writable && health.mode !== 2 && health.mode !== 4
        text: Design.UiText.get("启用独立整体验收")
        onClicked: migration.open()
    }
    Design.WorkbenchConfirmDialog {
        id: migration
        property string target: ""
        title: Design.UiText.get("启用独立整体验收")
        message: Design.UiText.get("保留原任务和已完成的验证。恢复后将核对成果文件，并在全部任务通过后进行整体验收。升级本身不派发任务。")
        primaryText: Design.UiText.get("启用独立整体验收")
        onAboutToShow: target = health.identity
        onPrimaryRequested: {
            if (target !== health.identity || !health.flow.canUpgrade) {
                health.failure = Design.UiText.get("任务状态已变化，请重新读取。")
            } else {
                health.failure = health.runtime.requirementFlowAction(target, 9) ? "" : Design.UiText.error(health.runtime.error)
            }
            close()
        }
    }
    Design.WorkbenchConfirmDialog {
        id: recovery
        property string target: ""
        property string snapshot: ""
        title: Design.UiText.get("从断点继续")
        message: Design.UiText.get("仅重新派发已结束的故障步骤。请先核对上次文件修改和外部操作，恢复可能消耗模型额度。")
        primaryText: Design.UiText.get("确认恢复")
        onAboutToShow: { target = health.identity; snapshot = JSON.stringify(health.flow.recovery) }
        onPrimaryRequested: {
            if (target !== health.identity || snapshot !== JSON.stringify(health.flow.recovery)) {
                health.failure = Design.UiText.get("任务状态已变化，请重新读取。")
            } else {
                health.failure = health.runtime.requirementFlowAction(target, 8) ? "" : Design.UiText.error(health.runtime.error)
            }
            close()
        }
    }
    Repeater {
        model: health.expanded ? (health.metrics.employees || []) : []
        delegate: Label {
            required property var modelData
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: (modelData.name || modelData.member.slice(0,8)) + "  ·  " + health.usage(modelData)
            color: Design.Theme.text
            font.pixelSize: Design.Theme.bodySize
            wrapMode: Text.Wrap
        }
    }
    Repeater {
        model: (health.metrics.tasks || []).filter(t => health.expanded || t.signal)
        delegate: Label {
            required property var modelData
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: [modelData.job, modelData.title, modelData.model, health.usage(modelData),
                   modelData.recoveries ? Design.UiText.get("恢复次数") + " " + modelData.recoveries : "",
                   Design.UiText.get(health.notices[modelData.signal] || health.faults[modelData.fault] || "")].filter(Boolean).join(" · ")
            wrapMode: Text.Wrap
            color: modelData.signal ? Design.Theme.warning : Design.Theme.secondary
            font.pixelSize: Design.Theme.captionSize
        }
    }
}
