#pragma once
#include "work_plan.h"
#include <algorithm>
#include <utility>
#include "delivery/evidence_items.h"
#include "delivery/local_web.h"
#include "delivery/delivery_cycle.h"
#include "delivery/requirement_acceptance.h"
#include "requirements/requirement_flow.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "runtime/workflow/delivery_plan.h"

namespace exagent::teams::orchestration::lead {
// 展示的是证据关联程度。即使逐项都有记录，也必须经过宿主的独立验收。
enum class Coverage : int { Unlinked = 0, Recorded = 1, Missing = 2, Ambiguous = 3 };
inline QJsonObject review(const QJsonObject &root, const QJsonObject &source, const QJsonObject &view,
                          bool graph) {
    using runtime_detail::find;
    const auto requirement = find(root, "requirements", view["requirement"].toString());
    const int revision = view["revision"].toInt();
    const auto versions = requirement["versions"].toArray();
    QString criteria;
    if (!requirement.isEmpty() && requirement["project"] == view["project"] &&
        revision > 0 && revision <= versions.size() && versions.at(revision-1).toObject()["revision"] == revision)
        criteria = versions.at(revision-1).toObject()["acceptance"].toString();

    QHash<QString, QJsonObject> tasks;
    for (const auto &v : view["responsibilities"].toArray()) {
        const auto work = v.toObject();
        tasks.insert(work["task"].toString(), work);
    }
    QJsonObject developer, verifier;
    QString plannedDeveloper, plannedVerifier;
    QJsonObject reportSummary;
    QHash<QString,QJsonObject> developers, validators;
    if (graph) {
        // 返工只沿原图实际派发顺序定位。自定义节点不能按名称推断为开发或验收。
        const auto definition = source["graph"].toObject();
        QHash<QString,int> stages;
        for (const auto &v : definition["nodes"].toArray()) {
            const auto node = v.toObject();
            const auto stage = deliveryPlan::stage(node);
            stages.insert(node["id"].toString(), int(stage));
            // 计划人选来自本批冻结快照。只能展示计划，不把预分配当作已执行。
            const auto member = source["snapshots"].toObject()[node["id"].toString()].toObject()["member"].toString();
            if (stage == deliveryPlan::Stage::Development) plannedDeveloper = member;
            if (stage == deliveryPlan::Stage::Acceptance) plannedVerifier = member;
            if (stage == deliveryPlan::Stage::Acceptance && criteria.isEmpty() && requirement.isEmpty() &&
                !source.contains("evidenceSource")) {
                const auto parts = node["prompt"].toString().split(QStringLiteral("\n验收标准："));
                if (parts.size() == 2) criteria = parts.last().left(4096);
            }
        }
        for (const auto &v : source["history"].toArray()) {
            const auto event = v.toObject();
            if (event["state"] != int(GraphTokenState::Task)) continue;
            const auto stage = deliveryPlan::Stage(stages.value(event["node"].toString()));
            if (stage == deliveryPlan::Stage::Development) {
                developer = tasks.value(event["task"].toString());
                // 投影行没有完整派发身份，拆分阶段须用原任务判断。
                if (workPlan::planning(source,find(root,"tasks",event["task"].toString()))) developer = {};
                verifier = {};
            } else if (stage == deliveryPlan::Stage::Acceptance) {
                verifier = tasks.value(event["task"].toString());
            }
        }
    } else {
        for (const auto &v : root["tasks"].toArray()) {
            const auto t = v.toObject();
            const auto work = tasks.value(t["id"].toString());
            if (work.isEmpty()) continue;
            if (work["node"] == "development") developers.insert(t["workflow"].toString(), work);
            if (work["node"] == "validation") validators.insert(t["workflow"].toString(), work);
        }
    }

    // 只取当前验收所指向的报告，避免拿上一版或局部补验证明整体通过。
    QJsonArray checked, missing, resolved;
    auto reportId = view["deliveryTask"].toString();
    // 缺证令牌尚未进入最终审批。只读唯一在等的验收报告，不跨并行分支拼接结论。
    if (graph && reportId.isEmpty() && source["state"] == int(GraphRunState::Running)) {
        QJsonObject waiting;
        for (const auto &entry : source["tokens"].toArray()) {
            const auto token = entry.toObject();
            if (token["state"] != int(GraphTokenState::Task) || token["wait"] != int(delivery::WaitReason::Evidence) ||
                !delivery::cycleCheck(source["graph"].toObject(),token["node"].toString())) continue;
            if (!waiting.isEmpty()) { waiting = {}; break; }
            waiting = token;
        }
        const auto id = waiting["task"].toString();
        if (!id.isEmpty() && tasks.contains(id) && tasks.value(id)["node"] == waiting["node"]) {
            const auto report = find(root,"tasks",id);
            const auto receipt = delivery::receipt(report);
            if (!delivery::version(report).isEmpty() && receipt["decision"] == int(VerificationDecision::Missing)) {
                reportId = id;
                verifier = tasks.value(id);
                checked = receipt["checked"].toArray();
                missing = receipt["missing"].toArray();
                reportSummary = {{"task",id},{"decision",receipt["decision"]},
                                 {"checkedCount",checked.size()},{"missingCount",missing.size()}};
                // 仅提示已确认清单对应的浏览器门槛，不暴露路径，也不推断证据文件是否存在。
                if (receipt["browser"].toObject().isEmpty()) {
                    for (const auto &path : report["deliveryFiles"].toObject().keys())
                        if (path.section('/', -1).compare("index.html",Qt::CaseInsensitive)==0)
                            reportSummary["hint"]=QStringLiteral("网页验收报告缺少同版浏览器截图和操作记录引用，请核对取证授权与原始证据");
                }
            }
        }
    }
    if (!graph && acceptanceCurrent(root,source)) {
        const auto report = acceptanceTask(root,source);
        if (report["state"] == int(TeamTaskState::Complete) && tasks.contains(report["id"].toString())) {
            QString error;
            const auto verdict = requirementVerdict(report["result"].toString(),false,&error);
            if (!verdict.isEmpty())
                reportSummary = {{"task",report["id"]},{"decision",verdict["decision"]}};
        }
    }
    if (graph && reportSummary.isEmpty() && !reportId.isEmpty() && tasks.contains(reportId)) {
        const auto report = find(root, "tasks", reportId);
        auto assessment = source["deliveryVerdict"].toObject();
        if (assessment.isEmpty()) {
            for (const auto &v : source["tokens"].toArray()) {
                const auto token = v.toObject();
                if (token["state"] != int(GraphTokenState::Approval)) continue;
                assessment = delivery::assessment(root, source, token);
                if (assessment["task"] == reportId) break;
            }
        }
        if (assessment["task"] == reportId && delivery::sameSource(assessment, report) &&
            assessment["version"] == view["deliveryVersion"] && report["state"] == int(TeamTaskState::Complete)) {
            verifier = tasks.value(reportId);
            checked = assessment["checked"].toArray();
            missing = assessment["missing"].toArray();
            resolved = assessment["resolved"].toArray();
            reportSummary = {{"task",reportId},{"decision",assessment["decision"]},
                             {"checkedCount",checked.size()},{"missingCount",missing.size()},
                             {"supplementedCount",resolved.size()}};
        }
    }

    // 同版补验可以只回答原缺项。沿宿主确认的直接前序回溯，较新报告的缺项不可被旧勾选抵消。
    struct Trace { QString report; QJsonArray checked; };
    QList<Trace> previous;
    if (graph && !reportSummary.isEmpty()) {
        auto current = find(root, "tasks", reportId);
        QSet<QString> visited{reportId};
        while (!current["dependencies"].toArray().isEmpty()) {
            const auto priorId = current["dependencies"].toArray().last().toString();
            if (visited.contains(priorId) || !tasks.contains(priorId) ||
                tasks.value(priorId)["node"] != verifier["node"]) break;
            const auto prior = find(root,"tasks",priorId);
            const auto original = delivery::receipt(prior);
            const auto follow = delivery::receipt(current);
            if (prior["workspace"] != current["workspace"] || prior["binding"] != current["binding"] ||
                prior["executionSnapshot"] != current["executionSnapshot"] ||
                delivery::version(prior).isEmpty() || delivery::version(prior) != delivery::version(current) ||
                original["decision"] != int(VerificationDecision::Missing) ||
                original["missing"].toArray().isEmpty() ||
                (follow["decision"] != int(VerificationDecision::Missing) &&
                 follow["decision"] != int(VerificationDecision::Passed)) ||
                !delivery::reconcileGaps(original["missing"].toArray(),follow,nullptr)) break;
            visited.insert(priorId);
            previous.append({priorId, original["checked"].toArray()});
            current = prior;
        }
    }
    // 只展示已关联到本版报告的宿主组次和预算。沿用前次同版证据时，新组优先，不暴露选择器和目录。
    QHash<QString,QJsonObject> groups;
    if(graph && source.contains("localWeb") && !reportSummary.isEmpty()) {
        const auto proofs=source["localWeb"].toObject()["proofs"].toObject();
        auto collect=[&](const QString &id) {
            const auto ref=delivery::receipt(find(root,"tasks",id))["browser"].toObject();
            if(!ref["record"].toString().endsWith("-index.json")) return;
            for(auto it=proofs.begin();it!=proofs.end();++it) {
                if(it.value()!=ref) continue;
                const auto task=find(root,"tasks",it.key());
                const auto scenes=QJsonDocument::fromJson(task["result"].toString().toUtf8()).object()["groups"].toArray();
                for(int i=0;i<scenes.size();++i) {
                    const auto scene=scenes.at(i).toObject();
                    const int ms=delivery::web::estimateMs(scene["actions"].toArray());
                    for(const auto &code:scene["codes"].toArray())
                        if(!groups.contains(code.toString()))
                            groups.insert(code.toString(),QJsonObject{{"plan",it.key()},{"group",i+1},{"estimateMs",ms}});
                }
                break;
            }
        };
        collect(reportId);
        if(!previous.isEmpty()) collect(previous.first().report);
    }
    const auto lines = criteria.split('\n');
    QHash<QString,int> occurrences;
    for (const auto &line : lines) {
        const auto id = delivery::gapId(line);
        ++occurrences[id.isEmpty() ? line.trimmed() : id];
    }
    // 对任务拆解只做一次索引，避免对每条验收标准重复扫描所有任务正文。
    QHash<QString,QSet<QString>> claimed;
    if (!graph) {
        for (const auto &v : source["jobs"].toArray()) {
            const auto job = v.toObject();
            const auto workflow = job["attempts"].toArray().last().toString();
            auto body = job["prompt"].toString().split('\n');
            body.append(job["title"].toString());
            for (const auto &text : body) {
                const auto code = delivery::gapId(text);
                claimed[code.isEmpty() ? text.trimmed() : code].insert(workflow);
            }
        }
    }
    QJsonArray rows;
    int linked = 0, gaps = 0, ambiguous = 0, unassigned = 0;
    for (qsizetype index = 0; index < lines.size(); ++index) {
        const auto line = lines.at(index).trimmed();
        if (line.isEmpty()) continue;
        const auto code = delivery::gapId(line);
        const auto key = code.isEmpty() ? line : code;
        auto matches = [&](const QString &text) {
            return text.trimmed() == line || (!code.isEmpty() && delivery::gapId(text) == code);
        };
        auto producer = developer, reviewer = verifier;
        bool conflict = occurrences.value(key) > 1;
        if (!graph) {
            // 旧拆解没有验收项外键，只有明确引用原行或独立编号时才认领。
            const auto claims = claimed.value(key);
            if (claims.size()>1) conflict = true;
            if (claims.size()==1) {
                producer = developers.value(*claims.cbegin());
                reviewer = validators.value(*claims.cbegin());
            }
        }
        auto count = [&](const QJsonArray &items) {
            return std::count_if(items.begin(), items.end(), [&](const QJsonValue &v) {return matches(v.toString());});
        };
        auto observed = count(checked) + count(resolved);
        const auto absent = count(missing);
        auto evidenceTask = reportId;
        if (!observed && !absent) {
            for (const auto &trace : std::as_const(previous)) {
                observed = count(trace.checked);
                if (!observed) continue;
                evidenceTask = trace.report;
                reviewer = tasks.value(evidenceTask);
                break;
            }
        }
        // 同一标准可以已有源码依据但仍缺浏览器记录，缺证优先。重复标准及多方认领仍不归并。
        // 同一份报告可按一个编号分别记录源码、截图和交互，证据条数不等于责任来源数。
        const auto coverage = conflict ? Coverage::Ambiguous : absent ? Coverage::Missing :
                              observed ? Coverage::Recorded : Coverage::Unlinked;
        linked += coverage == Coverage::Recorded;
        gaps += coverage == Coverage::Missing;
        ambiguous += conflict;
        unassigned += (producer.isEmpty() && plannedDeveloper.isEmpty()) || conflict;
        // 仅引用需求行和已授权详情中的任务标识，不输出报告原文、工作目录或会话。
        QJsonObject row{{"line", index+1}, {"code", code}, {"coverage", int(coverage)}};
        if (!conflict) {
            if(groups.contains(code)) row["capture"]=groups.value(code);
            row["producer"] = producer.value("task");
            row["reviewer"] = reviewer.value("task");
            if (producer.isEmpty() && !plannedDeveloper.isEmpty()) row["plannedProducer"] = plannedDeveloper;
            if (reviewer.isEmpty() && !plannedVerifier.isEmpty()) row["plannedReviewer"] = plannedVerifier;
            if (observed || absent) row["report"] = evidenceTask;
        }
        rows.append(row);
    }
    return {{"items",rows},{"report",reportSummary},{"total",rows.size()},{"recorded",linked},{"missing",gaps},
            {"ambiguous",ambiguous},{"unassigned",unassigned},{"unlinked",rows.size()-linked-gaps-ambiguous}};
}
}
