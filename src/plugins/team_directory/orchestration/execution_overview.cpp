#include "runtime/workflow/manager_capacity.h"
#include "plugins/team_directory/execution/queue_priority.h"
#include "delivery/delivery_outcome.h"
#include "work_plan.h"
#include "requirements/project_task.h"
#include "design_support.h"
#include "execution_overview.h"
#include "lead_review.h"
#include "lead_history.h"
#include <utility>
#include <algorithm>
#include "delivery/delivery_cycle.h"
#include "delivery/local_web.h"
#include "delivery/requirement_acceptance.h"
#include "flow_recovery.h"
#include "agent/codex/team_run_guard.h"
#include "requirements/requirement_flow.h"
#include "plugins/team_directory/runtime_helpers.h"

namespace exagent::teams::orchestration {
namespace {
// 仅用于展示，不能将摘要状态作为审批、重试或签收凭据。
enum class Progress : int {
    Unknown = 0, Active = 1, Paused = 2, Approval = 3, Evidence = 4,
    Reconcile = 5, Complete = 6, Cancelled = 7, Blocked = 8, Draft = 9, Queued = 10
};

// 负责人只解释当前事实。建议不对应任何可直接调用的操作，执行仍由原流程核权。
enum class LeadAction : int { Observe = 1, Coordinate = 2, External = 3, Decide = 4, Reconcile = 5, Archive = 6 };

QJsonObject recommendation(Progress progress, const QJsonObject &view) {
    const auto suggest = [&](LeadAction action, const QString &actor, const QString &until) {
        return QJsonObject{{"action", int(action)}, {"actor", actor}, {"until", until},
                           {"reason", view["next"]}, {"progress", int(progress)}};
    };
    switch (progress) {
    case Progress::Unknown:
        return suggest(LeadAction::Reconcile, QStringLiteral("项目负责人"), QStringLiteral("确认唯一归属前不派发"));
    case Progress::Reconcile:
        return suggest(LeadAction::Reconcile, QStringLiteral("原执行负责人"), QStringLiteral("核实原运行及副作用后再决定是否恢复"));
    case Progress::Approval:
        return suggest(LeadAction::Decide, QStringLiteral("授权审批人"), QStringLiteral("等待原审批入口记录决定，不代签"));
    case Progress::Paused:
    case Progress::Draft:
        return suggest(LeadAction::Decide, QStringLiteral("项目负责人"), QStringLiteral("等待明确的启动或恢复决定"));
    case Progress::Evidence:
        return suggest(LeadAction::Coordinate, QStringLiteral("独立验收人"), QStringLiteral("同版证据核实前不可签收，真人体验不得代填"));
    case Progress::Blocked:
        return suggest(LeadAction::External, QStringLiteral("责任节点负责人"), QStringLiteral("核清阻断原因和授权前不可重试"));
    case Progress::Queued:
    case Progress::Active:
        return suggest(LeadAction::Observe, QStringLiteral("原调度器"), QStringLiteral("等待依赖、资源或新回执，不重复派发"));
    case Progress::Complete:
        return suggest(LeadAction::Archive, QStringLiteral("项目负责人"), QStringLiteral("保留验收记录，不推断人工签收或发布"));
    case Progress::Cancelled:
        return suggest(LeadAction::Archive, QStringLiteral("项目负责人"), QStringLiteral("保留记录，不唤醒已取消任务"));
    }
    return {};
}

// 从原账本重建每次尝试的最后已知状态，不复制消息、执行正文或私有补验输入。
void appendAttempt(QList<QJsonObject> &events, const QJsonObject &task, const QString &node,
                   const QJsonObject &attempt, int sequence) {
    QJsonObject row{{"workflow", task["workflow"]}, {"node", node}, {"task", task["id"]},
                    {"assignment", task["assignment"]}, {"attempt", sequence}};
    for (const auto key : {"dispatch", "run", "state", "startedAt", "updatedAt"})
        if (attempt.contains(key)) row[key] = attempt[key];
    // 旧版只有图中人工核对路径可以保留状态 7；其余无来源记录的重试保持未知。
    if (attempt.contains("retryOrigin")) {
        row["retryOrigin"] = attempt["retryOrigin"];
        row["requeuedAt"] = attempt["requeuedAt"];
    } else if (attempt["state"] == int(TeamTaskState::Uncertain) && task["dispatch"] != attempt["dispatch"]) {
        row["retryOrigin"] = int(RetryOrigin::Manual);
    }
    // 事件键仅标识原账本中可观察的这一次状态；刷新和重启不生成新的身份。
    row["eventId"] = attempt["dispatch"].toString() + "/" + QString::number(attempt["state"].toInt())
        + "/" + attempt["updatedAt"].toString();
    if (attempt.contains("receiptDigest")) row["receiptDigest"] = attempt["receiptDigest"];
    if (attempt.contains("deliveryFiles")) row["fileCount"] = attempt["deliveryFiles"].toObject().size();
    events.append(row);
}
}

// 草稿只预检启动条件，不能反向占用已在运行的绑定流程。
static QSet<QString> ownershipConflicts(const QJsonObject &root, const QString &candidate) {
    QSet<QString> graphs, conflicts;
    const auto runs = root["graphRuns"].toArray();
    const auto flows = root["requirementFlows"].toArray();
    if (runs.isEmpty() || flows.isEmpty()) return {};
    QHash<QString, QString> workspaces, projects;
    for (const auto &v : root["bindings"].toArray()) {
        const auto binding = v.toObject();
        workspaces.insert(binding["id"].toString(), binding["workspace"].toString());
    }
    for (const auto &v : root["requirements"].toArray())
        projects.insert(v.toObject()["id"].toString(), v.toObject()["project"].toString());

    // 需求 ID 在账本内唯一。只检查明确关联该修订的主流程，独立图和补验不按名称猜测。
    QMultiHash<QString, QJsonObject> linked;
    for (const auto &v : runs) {
        const auto run = v.toObject();
        graphs.insert(run["id"].toString());
        const auto requirement = run["graph"].toObject()["requirementId"].toString();
        const auto state = GraphRunState(run["state"].toInt());
        if (!requirement.isEmpty() && !run.contains("evidenceSource") &&
            state != GraphRunState::Cancelled && state != GraphRunState::Complete && state != GraphRunState::Failed)
            linked.insert(requirement, run);
    }
    for (const auto &v : flows) {
        const auto flow = v.toObject();
        const auto ids = requirementFlowWorkflows(flow);
        for (const auto &id : ids)
            if (graphs.contains(id.toString())) conflicts.insert(id.toString());
        const auto state = RequirementFlowState(flow["state"].toInt());
        if ((state == RequirementFlowState::Draft && flow["id"] != candidate) || state == RequirementFlowState::Cancelled ||
            state == RequirementFlowState::Complete) continue;
        const auto requirement = flow["requirement"].toString();
        if (!linked.contains(requirement)) continue;
        QSet<QString> scope;
        for (const auto &binding : flow["bindings"].toArray())
            scope.insert(workspaces.value(binding.toString()));
        for (const auto &run : linked.values(requirement)) {
            if (run["project"] != projects.value(requirement) ||
                run["graph"].toObject()["requirementVersion"] != flow["revision"]) continue;
            for (const auto &binding : run["bindings"].toObject()) {
                if (!scope.contains(workspaces.value(binding.toString()))) continue;
                conflicts.insert(run["id"].toString());
                for (const auto &id : ids) conflicts.insert(id.toString());
                break;
            }
        }
    }
    return conflicts;
}

QSet<QString> conflictingWorkflows(const QJsonObject &root) {
    return ownershipConflicts(root, {});
}

QJsonObject executionOverview(const QJsonObject &root, ExecutionOwner owner, const QJsonObject &source,
                              const QSet<QString> &approvals, const QVariantMap &outcome,
                              const QVariantMap &origin) {
    const bool graph = owner == ExecutionOwner::Graph;
    const auto id = source["id"].toString();
    const auto definition = source["graph"].toObject();
    const auto requirement = graph ? definition["requirementId"] : source["requirement"];
    const auto project = graph ? source["project"] :
        runtime_detail::find(root, "requirements", requirement.toString()).value("project");
    const auto revision = graph ? definition["requirementVersion"] : source["revision"];
    QJsonObject view{{"owner", int(owner)}, {"source", id}, {"project", project},
                     {"requirement", requirement}, {"revision", revision}, {"version", source["version"]},
                     {"sourceState", source["state"]}};
    auto finish = [&](Progress state, const QString &next) {
        view["progress"] = int(state);
        view["next"] = next;
        // 恢复提示必须以最终判定为准，尤其不能把未知派发显示为正常推进。
        if (view.contains("managerPlan") && (state==Progress::Reconcile || state==Progress::Paused ||
            state==Progress::Blocked || state==Progress::Cancelled || state==Progress::Evidence ||
            state==Progress::Queued || (state==Progress::Approval && !view.value("managerPlan").toObject()["verified"].toInt()))) {
            auto plan=view.value("managerPlan").toObject();
            plan["next"]=next;
            view["managerPlan"]=plan;
        }
        const auto label = view["owner"] == int(ExecutionOwner::Unknown) ? QStringLiteral("归属待核对")
            : graph ? QStringLiteral("绑定流程 v%1").arg(source["version"].toInt())
                    : QStringLiteral("需求流程 R%1").arg(revision.toInt());
        view["summary"] = label + QStringLiteral(" · ") + next;
        auto advice = recommendation(state, view);
        // 同一份证据、同一派发的重复查询保持相同身份。重排、补验或审批变化会产生新依据。
        QJsonArray events;
        for (const auto &e : view.value("attempts").toArray()) events.append(e.toObject()["eventId"]);
        advice["key"] = runtime_detail::digest({{"source",id},{"revision",revision},{"advice",advice},
            {"events",events},{"coverage",view.value("coverage")},{"decision",view.value("deliveryDecision")},
            {"outcome",view.value("deliveryOutcome")},{"version",view.value("deliveryVersion")}});
        view["recommendation"] = advice;
        if (view["owner"].toInt() != int(ExecutionOwner::Unknown)) {
            QJsonArray rows;
            if (lead::history(view,rows)) view["decisionHistory"] = rows;
            else view["historyIssue"] = QStringLiteral("建议记录不可读取，请核对本机记录。");
        }
        return view;
    };
    const auto workflows = graph ? QSet<QString>{id} : currentRequirementWorkflows(source);
    const bool draft = !graph && source["state"] == int(RequirementFlowState::Draft);
    const auto conflicts = ownershipConflicts(root, draft ? id : QString{});
    auto unknown = [&] {
        view["owner"] = int(ExecutionOwner::Unknown);
        return finish(Progress::Unknown, QStringLiteral("请核对原批次与节点记录，勿重复派发"));
    };
    if (!draft && workflows.intersects(conflicts)) {
        view["owner"] = int(ExecutionOwner::Unknown);
        return finish(Progress::Unknown, QStringLiteral("两条流程占用同一批次或需求工作区，请保留一条执行路径"));
    }
    if (owner == ExecutionOwner::Unknown || id.isEmpty() || project.toString().isEmpty()) return unknown();

    bool approval = false, evidence = false, environment = false, input = false;
    QJsonArray waits;
    QSet<QString> pendingProofs,toolWaits,serviceWaits,queuedServices;
    QString proofStep;
    QHash<QString, QString> dispatched;
    if (graph) {
        if (origin.contains("sourceIssue")) return unknown();
        if (origin.contains("sourceRun")) {
            view["sourceRun"] = origin.value("sourceRun").toString();
            view["sourceTask"] = origin.value("sourceTask").toString();
            if (origin.contains("requirementId")) {
                view["requirement"] = origin.value("requirementId").toString();
                view["revision"] = origin.value("requirementVersion").toInt();
            }
        }
        // 复用已核对来源及版本的验收结论，完成任务本身不能证明验收通过。
        for (const auto key : {"deliveryTask", "deliveryVersion", "deliveryDecision", "deliveryOutcome"})
            if (outcome.contains(key)) view[key] = QJsonValue::fromVariant(outcome.value(key));
        evidence = outcome.value("deliveryDecision").toInt() == int(VerificationDecision::Missing);
        for (const auto &v : source["history"].toArray()) {
            const auto event = v.toObject();
            if (event["state"] != int(GraphTokenState::Task)) continue;
            const auto key = event["task"].toString();
            if (dispatched.contains(key) && dispatched.value(key) != event["node"].toString()) return unknown();
            dispatched.insert(key, event["node"].toString());
        }
        const auto verified = origin.value("dispatchedTasks").toStringList();
        if (verified.size() != dispatched.size()) return unknown();
        for (const auto &key : verified)
            if (!dispatched.contains(key)) return unknown();
        // 并行分支各自保留等待原因，审批不能遮住另一条分支的缺证或失联。
        for (const auto &v : source["tokens"].toArray()) {
            const auto token = v.toObject();
            if (token["state"] == int(GraphTokenState::Approval)) {
                approval = true;
                waits.append(QJsonObject{{"node", token["node"]}, {"progress", int(Progress::Approval)}});
            }
            if (token["state"] != int(GraphTokenState::Task)) continue;
            if (!dispatched.contains(token["task"].toString())) return unknown();
            if (source.contains("localWeb") && delivery::web::proof(source,token["task"].toString()).isEmpty())
                pendingProofs.insert(token["task"].toString());
            approval |= token["approvalPending"] == 1;
            if (token["approvalPending"]==1) toolWaits.insert(token["task"].toString());
            if (!token["engineWait"].toString().isEmpty()) serviceWaits.insert(token["task"].toString());
            if (token.contains("wait") || token.contains("queueReason")) {
                QJsonObject wait{{"node", token["node"]}, {"task", token["task"]}};
                for (const auto key : {"wait", "queueReason", "blockedByTask"})
                    if (token.contains(key)) wait[key] = token[key];
                waits.append(wait);
            }
            evidence |= token["wait"] == int(delivery::WaitReason::Evidence);
            environment |= token["wait"] == int(delivery::WaitReason::Environment);
            input |= token["wait"] == int(delivery::WaitReason::Input);
        }
    } else {
        approval = source["acceptanceReady"].toBool() ||
            (!source["jobs"].toArray().isEmpty() && source["deliveryConsent"] == 0);
        const auto review = source["stages"].toArray().at(2).toObject();
        approval |= source["jobs"].toArray().isEmpty() && review["state"] == int(TeamTaskState::Complete)
            && review["reviewDecision"] == 0 && source["verdict"].toObject()["decision"] == int(VerificationDecision::Passed)
            && source["verdict"].toObject()["score"].toInt() >= source["minScore"].toInt();
    }

    int unresolved=0, provenUnsent=0;
    bool uncertain = graph ? source["state"] == int(GraphRunState::Uncertain) : source.contains("pendingDispatch");
    int completed = 0, running = 0, queued = 0;
    QList<QJsonObject> events;
    QJsonArray responsibilities;
    auto team = source["team"].toString();
    for (const auto &v : root["tasks"].toArray()) {
        const auto task = v.toObject();
        const auto key = task["id"].toString();
        if (!workflows.contains(task["workflow"].toString()) || (graph && !dispatched.contains(key))) continue;
        const auto node = graph ? dispatched.value(key) : task["plan"].toObject()["key"].toString();
        if (task["project"] != project || node.isEmpty() ||
            (!graph && !source["bindings"].toArray().contains(task["binding"]))) return unknown();
        if (team.isEmpty()) team = task["team"].toString();
        if (team.isEmpty() || task["team"] != team) return unknown();
        dispatched.remove(key);
        int sequence = 0;
        for (const auto &old : task["checkpoints"].toArray())
            appendAttempt(events, task, node, old.toObject(), ++sequence);
        appendAttempt(events, task, node, task, ++sequence);
        const auto state = TeamTaskState(task["state"].toInt());
        // 员工已交卷而宿主还未登记浏览器证据时，不能把空闲员工数当作取证进度。
        if (state == TeamTaskState::Complete && pendingProofs.contains(key)) {
            const auto stage = deliveryPlan::stage(runtime_detail::find(source["graph"].toObject(),"nodes",node));
            if (stage == deliveryPlan::Stage::Development && !workPlan::planning(source,task))
                proofStep = QStringLiteral("开发已交付，等待宿主完成浏览器取证");
            if (stage == deliveryPlan::Stage::Acceptance && task["title"] == delivery::web::planTitle)
                proofStep = QStringLiteral("独立验收计划已提交，等待宿主完成浏览器复验");
        }
        // 只关联本次派发的任职与证据索引。历史断点留在 attempts，不能充当本轮成果。
        QJsonObject work{{"task", key}, {"node", node}, {"assignment", task["assignment"]},
                         {"member", task["executionSnapshot"].toObject()["member"]},
                         {"state", int(state)}, {"dispatch", task["dispatch"]},
                         {"dependencies", task["dependencies"]}};
        if (state == TeamTaskState::Complete) {
            // 只公开汇总后的提交号，不能把读工作树的基线当作写入成果。
            const auto tree = task.value("parallel").toObject();
            if (tree["mode"] == "write" && !tree["commit"].toString().isEmpty())
                work["deliveryVersion"] = tree["commit"];
            if (task.contains("receiptDigest")) work["receiptDigest"] = task["receiptDigest"];
            if (task.contains("deliveryFiles")) {
                work["fileCount"] = task["deliveryFiles"].toObject().size();
                // 按该次交付记录的冻结清单计算版本，不能为历史信箱套用最新验收摘要。
                if (graph) work["deliveryVersion"]=delivery::version(task);
            }
            if (view.value("deliveryTask") == key) work["deliveryDecision"] = view.value("deliveryDecision");
        }
        if(task.contains("scheduling")) work["scheduling"]=task["scheduling"];
        if (state==TeamTaskState::Uncertain || state==TeamTaskState::Failed) ++unresolved;
        // 仅查询本批仍占用节点的原派发，沿用执行器的未发送证明及退避计算，不在展示路径触发恢复。
        if (graph && source.contains("managerDigest") &&
            (state==TeamTaskState::Failed || state==TeamTaskState::Uncertain || state==TeamTaskState::Starting)) {
            for (const auto &entry:source["tokens"].toArray()) {
                const auto token=entry.toObject();
                if (token["task"]!=key || token["state"]!=int(GraphTokenState::Task)) continue;
                const auto binding=runtime_detail::find(root,"bindings",task["binding"].toString());
                const auto record=codex::guard::receiptFor(task["run"].toString(),runtime_detail::executionSession(task,binding),
                                                          task["dispatch"].toString());
                const auto retry=startupRetry(source,task,record);
                QString reason=QStringLiteral("核对原回执，禁止重复派发");
                if (record["phase"]==codex::guard::Completed) reason=QStringLiteral("回执已到，等待核对");
                else if (state==TeamTaskState::Starting) reason=QStringLiteral("等待原连接确认");
                else if (retry.remaining && !task.contains("parallel") && !task.contains("deliveryFiles") &&
                         source["state"]==int(GraphRunState::Uncertain)) {
                    ++provenUnsent;
                    reason=QStringLiteral("%1，已确认未发送，最早 %2 再核权，剩余 %3 次")
                        .arg(retry.reason,QDateTime::fromMSecsSinceEpoch(retry.next).toString("MM-dd HH:mm:ss"))
                        .arg(retry.remaining);
                }
                auto records=view.value("managerRecovery").toArray();
                records.append(QJsonObject{{"task",key},{"dispatch",task["dispatch"]},{"run",task["run"]},{"reason",reason}});
                view["managerRecovery"]=records;
                break;
            }
        }
        responsibilities.append(work);
        uncertain |= state == TeamTaskState::Uncertain;
        // 工具等待继续持有工作区和权限租约，但从实际执行统计中分列；不从进程存在推断正在生成。
        if (source.contains("phases") && state==TeamTaskState::Running && approvals.contains(key)) toolWaits.insert(key);
        running += (state == TeamTaskState::Running || state == TeamTaskState::Starting) &&
                   (!source.contains("phases") || (!toolWaits.contains(key) && !serviceWaits.contains(key)));
        completed += state == TeamTaskState::Complete;
        queued += state == TeamTaskState::Queued;
        if (state == TeamTaskState::Queued && serviceWaits.contains(key)) queuedServices.insert(key);
        if (state == TeamTaskState::Running && approvals.contains(key)) {
            approval = true;
            waits.append(QJsonObject{{"task", key}, {"node", node}, {"progress", int(Progress::Approval)}});
        }
        if (!graph && state == TeamTaskState::Complete && (node == "validation" || node == "acceptance") &&
            (node != "acceptance" || acceptanceCurrent(root, source)) &&
            classifyStep(task) == FlowFault::MissingEvidence) {
            evidence = true;
            waits.append(QJsonObject{{"task", key}, {"node", node}, {"progress", int(Progress::Evidence)}});
        }
    }
    if (!dispatched.isEmpty()) return unknown();
    // 旧断点不含所有中间状态，仅按原始记录时间展示，不合成发送、签收等事件。
    std::stable_sort(events.begin(), events.end(), [](const auto &a, const auto &b) {
        return a["updatedAt"].toString() < b["updatedAt"].toString();
    });
    QJsonArray attempts;
    for (const auto &event : std::as_const(events)) attempts.append(event);
    view["responsibilities"] = responsibilities;
    view["team"] = team;
    view["attempts"] = attempts;
    view["completedTasks"] = completed;
    view["runningTasks"] = running;
    view["queuedTasks"] = queued;
    if (graph && source.contains("phases")) {
        // 只统计当前派发，不把已归档的上次尝试计为新任务。预测不包含尚未发生的返工。
        serviceWaits.subtract(toolWaits);
        view["toolWaits"]=toolWaits.size();
        view["serviceWaits"]=serviceWaits.size();
        // 保留队列总数供原调用方查看，分列展示时只去掉同时等待连接的排队项。
        view["queuedServiceWaits"]=queuedServices.intersect(serviceWaits).size();
        if (source.contains("managerDigest")) {
            // 只用本批已派发的等待样本，避免暴露其他项目的工作量，审批和服务恢复不推测完成时间。
            QList<qint64> samples;
            int held=0;
            for (const auto &v:responsibilities) {
                const auto row=v.toObject();
                const auto state=TeamTaskState(row["state"].toInt());
                if (state==TeamTaskState::Starting || state==TeamTaskState::Running || state==TeamTaskState::Uncertain) ++held;
                const auto wait=row["scheduling"].toObject()["waitMs"].toInteger(-1);
                if (state==TeamTaskState::Complete && wait>=0) samples.append(wait);
            }
            std::sort(samples.begin(),samples.end());
            QJsonArray queue;
            for (const auto &v:source["tokens"].toArray()) {
                const auto token=v.toObject();
                if (token["taskState"]!=int(TeamTaskState::Queued) || !token.contains("queueMs")) continue;
                const auto elapsed=token["queueMs"].toInteger();
                const int reason=token["queueReason"].toInt();
                QJsonObject item{{"task",token["task"]},{"reason",reason},{"waitMs",elapsed},
                    {"priorityInMs",qMax<qint64>(0,queuePriority::protectedAfterMs-elapsed)}};
                if ((reason==2 || reason==3 || reason==7) && samples.size()>=3 && samples.at(samples.size()/2)>elapsed)
                    item["estimateMs"]=samples.at(samples.size()/2)-elapsed;
                queue.append(item);
            }
            view["managerResources"]=QJsonObject{{"held",held},{"queue",queue},{"samples",samples.size()}};
        }
        const auto used=responsibilities.size();
        const auto remaining=qMax<qsizetype>(0,taskCapacity(source)-used);
        const auto required=minimumRemaining(source);
        view["taskBudget"]=QJsonObject{{"used",used},{"remaining",remaining},{"minimum",required},
            {"margin",remaining-required},{"stages",capacityStages(source)},{"stage",qMin<qsizetype>(capacityStages(source),1+used/GraphTaskLimit)},
            {"eventRoom",eventCapacity(source)-source["history"].toArray().size()}};
        QJsonArray milestones;
        for (const auto &v:source["history"].toArray()) {
            const auto event=v.toObject();
            if (event["state"]!=int(GraphTokenState::Task)) continue;
            const auto node=runtime_detail::find(definition,"nodes",event["node"].toString());
            const auto stage=deliveryPlan::stage(node);
            if (!deliveryPlan::review(stage) && stage!=deliveryPlan::Stage::Acceptance) continue;
            const auto task=runtime_detail::find(root,"tasks",event["task"].toString());
            if (task["state"]!=4 || delivery::receipt(task)["decision"]!=1) continue;
            milestones.append(QJsonObject{{"task",task["id"]},{"stage",int(stage)},{"title",task["title"]},
                {"at",task["updatedAt"]}});
        }
        view["milestones"]=milestones;
    }
    view["coverage"] = lead::review(root, source, view, graph);
    if (graph && source.contains("managerDigest")) {
        // 只使用现有核验投影，不重复读取附件。每轮按当前版本重算，缺证优先于已记录。
        const auto coverage=view["coverage"].toObject();
        const auto report=coverage["report"].toObject();
        const auto definition=source["graph"].toObject();
        const auto version=view["deliveryVersion"].toString();
        const auto count=coverage["total"].toInt();
        const bool complete=count>0 && coverage["recorded"]==count && coverage["unassigned"]==0 &&
            !version.isEmpty() && report["task"]==view["deliveryTask"] &&
            report["decision"]==int(VerificationDecision::Passed) &&
            view["deliveryDecision"]==int(VerificationDecision::Passed) &&
            (source["state"]==int(GraphRunState::Running) || view["deliveryOutcome"]==int(delivery::Outcome::Accepted));
        QStringList gaps;
        for (const auto &entry:coverage["items"].toArray()) {
            const auto item=entry.toObject();
            if (item["coverage"]!=int(lead::Coverage::Recorded)) gaps.append(item["code"].toString());
        }
        const bool blocked=source["state"]!=int(GraphRunState::Running);
        const auto next=complete ? (blocked ? QStringLiteral("已签收") : QStringLiteral("等待用户签收")) :
            blocked ? QStringLiteral("核对暂停或终止原因") :
            coverage["missing"].toInt()>0 ? QStringLiteral("核对同版缺证") : QStringLiteral("继续按依赖执行");
        view["managerPlan"]=QJsonObject{{"revision",definition["requirementVersion"]},{"version",version},
            {"total",count},{"verified",complete ? count : 0},{"pending",QJsonArray::fromStringList(gaps)},{"next",next}};
    }
    if (graph && source["managerPolicy"]==1) {
        // 由原批次账本投影阶段记录，重开后仍能核对历史。旧阶段的通过不代替最新版本验收。
        QJsonArray stages;
        QSet<QString> seen;
        for (const auto &v:source["history"].toArray()) {
            const auto event=v.toObject();
            const auto id=event["task"].toString();
            if (event["state"]!=4 || id.isEmpty() || seen.contains(id)) continue;
            seen.insert(id);
            const auto row=runtime_detail::find(root,"tasks",id);
            if (row["workflow"]!=source["id"] || row["state"]!=4) continue;
            const auto title=row["title"].toString();
            if (!title.contains("复审") && !title.contains("评审") && !title.contains("验收")) continue;
            if (title==delivery::web::planTitle) continue;
            stages.append(QJsonObject{{"task",id},{"title",title},{"at",event["at"]},{"decision",delivery::receipt(row)["decision"]}});
        }
        auto plan=view.value("managerPlan").toObject();
        plan["stages"]=stages;
        view["managerPlan"]=plan;
    }
    if (graph) {
        const auto units=workPlan::summary(root,source);
        if (!units.isEmpty()) view["workPlan"]=units;
        if (source.contains("managerDigest") && !units.isEmpty()) {
            // 每个已归并问题只汇报一次。只投影编号、复审状态和定位目标，不转发答复正文。
            QJsonArray reports;
            QSet<QString> seen;
            for (const auto &unit:units) {
                const auto row=unit.toObject();
                const auto id=row["question"].toString();
                if (id.isEmpty() || seen.contains(id)) continue;
                seen.insert(id);
                const auto answers=row["children"].toArray(), reviews=row["reviews"].toArray();
                QJsonObject report{{"code",row["code"]},{"status",row["status"]},{"parent",row["parent"]},
                                   {"recipient",row["recipient"]},{"needs",row["needs"]}};
                if (!answers.isEmpty()) report["answer"]=answers.last();
                if (!reviews.isEmpty()) report["review"]=reviews.last();
                // 冲突只冻结关联分支。汇报不能误导用户认为仍会自主解除。
                if (row["status"]==collaboration::Escalated && source["state"]==int(GraphRunState::Running)) {
                    auto plan=view.value("managerPlan").toObject();
                    plan["next"]=QStringLiteral("专业冲突待用户裁决");
                    view["managerPlan"]=plan;
                }
                reports.append(report);
            }
            view["managerReports"]=reports;
        }
        for (const auto &unit : units) {
            const auto row=unit.toObject();
            if (row["status"]!=collaboration::Escalated || !row.contains("question")) continue;
            input=true;
            waits.append(QJsonObject{{"task",row["active"]},{"question",row["question"]},
                                     {"progress",int(Progress::Blocked)}});
        }
        const auto support=designSupport::trace(root,source);
        if (!support.isEmpty()) view["designSupport"]=support;
    }
    // 终态不沿用旧令牌的等待提示。未决执行仍需要核对，即使上层已取消。
    // 所有未决派发均有未发送证明时才显示自动复核，混有未知结果时仍需人工核对。
    if (uncertain && unresolved>0 && provenUnsent==unresolved)
        return finish(Progress::Reconcile,QStringLiteral("等待自动复核权限与连接，请勿手工重发"));
    if (uncertain) return finish(Progress::Reconcile, QStringLiteral("执行结果待核对，请检查原派发与会话，勿重发"));
    if (graph ? source["state"] == int(GraphRunState::Cancelled) : source["state"] == int(RequirementFlowState::Cancelled))
        return finish(Progress::Cancelled, QStringLiteral("已取消，保留原执行记录"));
    if (graph ? source["state"] == int(GraphRunState::Complete) : source["state"] == int(RequirementFlowState::Complete))
        return finish(Progress::Complete, QStringLiteral("流程已结束，签收情况以验收记录为准"));
    if (draft) {
        if (workflows.intersects(conflicts))
            return finish(Progress::Unknown, QStringLiteral("草稿未启动，同一工作区已有绑定流程，请查看原批次"));
        return finish(Progress::Draft, QStringLiteral("等待确认启动"));
    }
    if (graph ? source["state"] == int(GraphRunState::Paused) : source["state"] == int(RequirementFlowState::Paused))
        return finish(Progress::Paused, QStringLiteral("已暂停，请核对原流程后决定是否恢复"));
    if (graph && source["state"] == int(GraphRunState::Failed) && evidence)
        return finish(Progress::Evidence, QStringLiteral("流程已停止，验收缺证，请核对原版本报告"));
    if (graph && source["state"] == int(GraphRunState::Failed))
        return finish(Progress::Blocked, QStringLiteral("执行失败，请核对失败节点和原回执"));
    view["waits"] = waits;
    const auto hint = view["coverage"].toObject()["report"].toObject()["hint"].toString();
    if (evidence && !hint.isEmpty())
        return finish(Progress::Evidence, hint + (approval ? QStringLiteral("，另有审批等待处理") : QString{}));
    if (evidence) return finish(Progress::Evidence, approval ?
        QStringLiteral("待核对同版证据，另有审批等待处理") : QStringLiteral("缺少证据，请核对同版报告及补验记录"));
    for (auto v : waits)
        if (v.toObject().contains("question"))
            return finish(Progress::Blocked,QStringLiteral("专业冲突待负责人核对及用户裁决，其他独立任务可继续"));
    if ((!graph && source["state"] == int(RequirementFlowState::Blocked)) || environment || input)
        return finish(Progress::Blocked, environment ? QStringLiteral("请核对取证环境与授权") :
            input ? QStringLiteral("请核对节点输入") : QStringLiteral("请核对阻塞阶段及恢复条件"));
    if (approval) return finish(Progress::Approval, QStringLiteral("等待人工确认，请查看原审批或验收入口"));
    if (source.contains("phases") && !running && !serviceWaits.isEmpty())
        return finish(Progress::Queued,QStringLiteral("等待模型连接或服务恢复"));
    if (queued && !running) return finish(Progress::Queued, QStringLiteral("等待调度，请查看依赖与资源占用"));
    if (queued && running)
        return finish(Progress::Active, QStringLiteral("执行中 %1 项，排队 %2 项，已完成 %3 项").arg(running).arg(queued).arg(completed));
    if (!proofStep.isEmpty() && !running) return finish(Progress::Active, proofStep);
    return finish(Progress::Active, QStringLiteral("原流程推进中，执行中 %1 项，已完成 %2 项").arg(running).arg(completed));
}
}
