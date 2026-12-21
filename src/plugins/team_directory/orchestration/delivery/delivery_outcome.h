#pragma once
#include "runtime/workflow/graph_execution.h"
#include "plugins/team_directory/runtime_helpers.h"
#include <QJsonDocument>

namespace exagent::teams::delivery {
// 仅表示该批次冻结快照上的历史裁定，不授权发布，也不修改运行、需求或后续补证的状态。
enum class Outcome : int { Unconfirmed = 0, Accepted = 1, Deferred = 2 };

// 兼容原有复测协议。只识别单路径末尾的完整「复测 → 判定 → 等待并确认 → 结束」。
// 任意普通审批、启动授权、多路汇合、缺失或相互矛盾的记录都不推断为已验收。
inline QVariantMap outcome(const QJsonObject &run, const QHash<QString,QJsonObject> &tasks,
                           const QVariantMap &origin) {
    using namespace orchestration;
    const QVariantMap unknown{{"deliveryOutcome",int(Outcome::Unconfirmed)}};
    const auto events = run["history"].toArray();
    const auto tokens = run["tokens"].toArray();
    if (run["state"] != int(GraphRunState::Complete) || origin.contains("sourceIssue") ||
        events.size() < 6 || tokens.size() != 1 || run["version"].toInt() < 1)
        return unknown;
    const auto token = tokens.first().toObject();
    const auto tail = [&](int offset) { return events.at(events.size()-offset).toObject(); };
    const auto end = tail(1)["node"].toString();
    const auto gate = tail(2)["node"].toString();
    const auto route = tail(4)["node"].toString();
    const auto tester = tail(5)["node"].toString();
    const auto taskId = tail(5)["task"].toString();
    const auto task = tasks.value(taskId);
    const auto context = token["context"].toArray();
    if (token["state"] != int(GraphTokenState::Complete) || token["node"] != end ||
        context.isEmpty() || context.last() != taskId || taskId.isEmpty() ||
        tail(6)["state"] != 1 || tail(6)["node"] != tester || tail(6)["task"] != taskId ||
        tail(5)["state"] != 4 || tail(4)["state"] != 4 || tail(3)["state"] != 2 ||
        tail(3)["node"] != gate || tail(2)["state"] != 4 || tail(1)["state"] != 4 ||
        !origin.value("dispatchedTasks").toStringList().contains(taskId) ||
        task["state"] != int(TeamTaskState::Complete) || task["binding"] != run["bindings"].toObject()[tester])
        return unknown;
    const auto graph = run["graph"].toObject();
    const auto node = [&](const QString &id) { return runtime_detail::find(graph,"nodes",id); };
    if (node(end)["kind"] != int(GraphNodeKind::End) || node(route)["kind"] != int(GraphNodeKind::Condition) ||
        node(tester)["kind"] != int(GraphNodeKind::Employee) || node(tester)["name"] != QStringLiteral("复测 · 浏览器与交付") ||
        node(route)["name"] != QStringLiteral("复测判定"))
        return unknown;

    // decision 是此双分支协议的数字结果，不能套用到其他流程或从自然语言摘要猜测。
    QString pass, hold;
    const QJsonObject rule{{"field","decision"},{"op",1},{"value",1}};
    QHash<QString,QStringList> exits;
    for (const auto &item : graph["edges"].toArray()) {
        const auto edge = item.toObject();
        const auto to = edge["to"].toString();
        exits[edge["from"].toString()].append(to);
        if (edge["from"] != route) continue;
        const auto label = edge["label"].toString();
        if (label == "default") hold = to;
        else if (QJsonDocument::fromJson(label.toUtf8()).object() == rule) pass = to;
    }
    if (pass.isEmpty() || hold.isEmpty() || exits.value(route).size()!=2 ||
        exits.value(tester) != QStringList{route} || exits.value(pass) != QStringList{end} ||
        exits.value(hold) != QStringList{end} || node(pass)["kind"] != int(GraphNodeKind::Approval) ||
        node(hold)["kind"] != int(GraphNodeKind::Approval) ||
        node(pass)["name"] != QStringLiteral("整体验收 · 等待用户确认") ||
        node(hold)["name"] != QStringLiteral("证据不足或异常 · 暂缓交付"))
        return unknown;
    QString error;
    const int decision = graphOutput(task["result"].toString(), &error)["decision"].toInt();
    if (!error.isEmpty() || decision < 1 || decision > 3 || gate != (decision==1 ? pass : hold))
        return unknown;
    return {{"deliveryOutcome",int(decision==1 ? Outcome::Accepted : Outcome::Deferred)},
            {"deliveryDecision",decision},{"deliveryTask",taskId},{"deliveryGate",gate},
            {"deliveryConfirmedAt",tail(2)["at"].toString()}};
}
}
