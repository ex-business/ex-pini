#include "graph_delivery.h"
#include "plugins/team_directory/projects/project_routes.h"
#include "delivery_cycle.h"
#include "delivery_lineage.h"
#include "plugins/team_directory/execution/parallel_record.h"

namespace exagent::teams::delivery {
using namespace runtime_detail;
using namespace orchestration;

// 只接受汇合后最后一个员工的报告。保留的子令牌只证明分支已到达，不是新的验收对象。
QJsonObject assessment(const QJsonObject &root, const QJsonObject &run, const QJsonObject &token) {
    const auto context = token["context"].toArray();
    if (context.isEmpty() || !token["frames"].toArray().isEmpty())
        return {};
    for (auto v : run["tokens"].toArray()) {
        const auto other = v.toObject();
        if (other["id"] != token["id"] && other["state"] != int(GraphTokenState::Complete))
            return {};
    }
    const auto task = find(root, "tasks", context.last().toString());
    const auto tree = task["parallel"].toObject();
    const auto check = receipt(task);
    const auto pin = focus(root, run, task);
    const auto graph = run["graph"].toObject();
    QJsonObject result{{"gate", token["node"]},
                       {"task", task["id"]},
                       {"version", pin["version"]},
                       {"requirement", graph["requirementId"].toString()},
                       {"revision", graph["requirementVersion"].toInt()},
                       {"report", pin["report"]},
                       {"decision", int(VerificationDecision::Missing)}};
    if (!verifier(graph, dispatchedNode(run, task)) || version(task).isEmpty() ||
        (!tree.isEmpty() && tree["mode"] != "read"))
        return result;
    int order = 0;
    QString candidate;
    // 所有分支都必须来自同一授权目录，验证基线必须是最后一次成功汇总的组合提交。
    for (auto v : context) {
        const auto prior = find(root, "tasks", v.toString());
        const auto row = prior["parallel"].toObject();
        if (prior["state"] != int(TeamTaskState::Complete) || dispatchedNode(run, prior).isEmpty() ||
            prior["workspace"] != task["workspace"] || row["source"] != tree["source"])
            return result;
        if (!row.isEmpty() && version(prior).isEmpty())
            return result;
        if (row["mode"] == "write") {
            if (row["order"].toInt() <= 0)
                return result;
            if (row["order"].toInt() > order) {
                order = row["order"].toInt();
                candidate = version(prior);
            }
        }
    }
    if (order && (candidate != version(task) || tree["base"] != candidate))
        return result;
    const auto original = check["missing"].toArray();
    result["missing"] = pin["missing"];
    result["checked"] = check["checked"];
    QJsonArray supplemented;
    for (auto item : original)
        if (!pin["missing"].toArray().contains(item))
            supplemented.append(item);
    result["resolved"] = supplemented;
    result["supplemented"] = supplemented.size();
    const int decision = check["decision"].toInt();
    if (decision == int(VerificationDecision::Rework))
        result["decision"] = decision;
    else if (pin["missing"].toArray().isEmpty() &&
             (!check["checked"].toArray().isEmpty() || !original.isEmpty()) &&
             (decision == int(VerificationDecision::Passed) ||
              (decision == int(VerificationDecision::Missing) && !original.isEmpty())))
        result["decision"] = int(VerificationDecision::Passed);
    return result;
}

// 主会话、流程详情和项目成果只读同一裁定。没有显式用途的新批次绝不从名称推断批准。
QVariantMap verdict(const QJsonObject &root, const QJsonObject &run, const QVariantMap &origin) {
    QVariantMap view{{"deliveryOutcome", int(Outcome::Unconfirmed)}};
    if (origin.contains("sourceIssue"))
        return view;
    auto review = run["deliveryVerdict"].toObject();
    if (review.isEmpty()) {
        for (auto v : run["tokens"].toArray()) {
            const auto t = v.toObject();
            if (t["state"] != int(GraphTokenState::Approval) ||
                !finalGate(find(run["graph"].toObject(), "nodes", t["node"].toString())))
                continue;
            if (run["state"] != int(GraphRunState::Running))
                return view;
            review = assessment(root, run, t);
            break;
        }
    }
    if (review.isEmpty() ||
        !origin.value("dispatchedTasks").toStringList().contains(review["task"].toString()))
        return view;
    view["deliveryTask"] = review["task"].toString();
    view["deliveryVersion"] = review["version"].toString();
    view["deliveryDecision"] = review["decision"].toInt();
    view["deliveryGate"] = review["gate"].toString();
    view["deliverySupplemented"] = review["supplemented"].toInt();
    if (review["outcome"] == int(Outcome::Deferred) && run["state"] == int(GraphRunState::Failed))
        view["deliveryOutcome"] = int(Outcome::Deferred);
    if (review["outcome"] == int(Outcome::Accepted) && run["state"] == int(GraphRunState::Complete) &&
        review["decision"] == int(VerificationDecision::Passed)) {
        const auto events = run["history"].toArray();
        const auto report = find(root, "tasks", review["task"].toString());
        const auto gate = find(run["graph"].toObject(), "nodes", review["gate"].toString());
        if (events.size() >= 3 && finalGate(gate) && sameSource(review, report) &&
            events.at(events.size() - 3).toObject()["node"] == gate["id"] &&
            events.at(events.size() - 3).toObject()["state"] == 2 &&
            events.at(events.size() - 2).toObject()["node"] == gate["id"] &&
            events.at(events.size() - 2).toObject()["state"] == 4 &&
            review["revision"].toInt() == origin.value("requirementVersion").toInt() &&
            review["requirement"].toString() == origin.value("requirementId").toString())
            view["deliveryOutcome"] = int(Outcome::Accepted);
    }
    if (view.value("deliveryOutcome").toInt())
        view["deliveryConfirmedAt"] = review["at"].toString();
    return view;
}
} // namespace exagent::teams::delivery

namespace exagent::teams {
using namespace runtime_detail;
// 补验没有业务依赖，不能借用原报告作者的读取权限。启动、投递与收取结果时都校验实际接收人。
bool TeamRuntime::checkVerifier(const QJsonObject &binding, QString *error) {
    const auto settings =
        QJsonObject::fromVariantMap(m_host.chat.agent()->teamSessionSettings(binding["session"].toString()));
    if (settings["write"] != 0 || settings["fullAccess"] != 0) {
        *error = QStringLiteral("整体验收需要只读验证员工。");
        return false;
    }
    LocalAssignmentContext allowed;
    return context(binding["assignment"].toString(), binding["grant"].toString(),
                   binding["workspace"].toString(), "artifact.read", &allowed, error);
}

bool TeamRuntime::checkDeliverySource(const QJsonObject &root, const QJsonObject &task,
                                      const QString &workspace, QString *error) {
    const auto binding = find(root, "bindings", task["binding"].toString());
    LocalAssignmentContext ctx;
    if (binding["workspace"] != workspace || task["workspace"] != workspace ||
        !validateBinding(binding, &ctx, error, task["executionSnapshot"].toObject()) ||
        !matchesExecution(task["executionSnapshot"].toObject(),ctx.execution) ||
        !context(binding["assignment"].toString(), binding["grant"].toString(), workspace, "artifact.read",
                 &ctx, error)) {
        if (error->isEmpty())
            *error = delivery::versionIssue;
        return false;
    }
    const auto settings = m_host.chat.agent()->teamSessionSettings(binding["session"].toString());
    if (!delivery::verifyTree(task, settings.value("executionCwd").toString())) {
        *error = delivery::versionIssue;
        return false;
    }
    return true;
}

bool TeamRuntime::confirmDelivery(const QJsonObject &root, QJsonObject &run, const QJsonObject &token,
                                  bool approved, QString *error) {
    const auto graph = run["graph"].toObject();
    if (!delivery::finalGate(find(graph, "nodes", token["node"].toString()))) {
        // 历史模板的普通审批仍是人工决定；汇合后验收通过也要在确认时重查原版。
        const auto chain = token["context"].toArray();
        if (!approved || chain.isEmpty()) return true;
        const auto prior = find(root,"tasks",chain.last().toString());
        const auto source = delivery::dispatchedNode(run,prior);
        if (source.isEmpty() || !delivery::cycleCheck(graph, source)) return true;
        const auto report = delivery::receipt(prior);
        if (report["decision"] != int(orchestration::VerificationDecision::Passed) ||
            !report["missing"].toArray().isEmpty() || report["checked"].toArray().isEmpty()) {
            *error = QStringLiteral("技术验收尚未通过。"); return false;
        }
        return checkVerifier(find(root,"bindings",prior["binding"].toString()),error) &&
               checkDeliverySource(root,prior,prior["workspace"].toString(),error);
    }
    auto review = delivery::assessment(root, run, token);
    if (approved) {
        const auto origin =
            delivery::origins(root, run["project"].toString(), nullptr, run).value(run["id"].toString());
        const auto task = find(root, "tasks", review["task"].toString());
        if (origin.contains("sourceIssue") || origin.contains("sourceLock") ||
            !origin.value("dispatchedTasks").toStringList().contains(review["task"].toString()) ||
            review["decision"] != int(orchestration::VerificationDecision::Passed)) {
            *error = QStringLiteral("整体验收尚未通过，请核对版本、报告及待补验项。");
            return false;
        }
        // 与标准需求终审相同，在人工确认时重新核对文件、任职及权限。只读验证员工不能变成写入者。
        const auto binding = find(root, "bindings", task["binding"].toString());
        if (!checkVerifier(binding, error))
            return false;
        if (!checkDeliverySource(root, task, task["workspace"].toString(), error) ||
            !routes::checkOriginalFiles(run,error))
            return false;
    }
    review["gate"] = token["node"];
    review["outcome"] = int(approved ? delivery::Outcome::Accepted : delivery::Outcome::Deferred);
    review["at"] = now();
    run["deliveryVerdict"] = review;
    return true;
}
} // namespace exagent::teams
