#pragma once
#include "delivery/graph_delivery.h"
#include "requirements/requirement_flow.h"
#include "plugins/team_directory/runtime_helpers.h"
#include <QDateTime>

namespace exagent::teams::orchestration {
// 仅汇总本批次宿主登记的派发。耗时按墙钟计算，不能把并行任务耗时相加当成交付时间。
inline QVariantMap retrospective(const QJsonObject &root, const QJsonObject &run, const AgentController *agent) {
    using namespace runtime_detail;
    const auto events=run["history"].toArray();
    const auto graph=run["graph"].toObject();
    QSet<QString> dispatched;
    QHash<QString,QString> nodes, sessions;
    for (const auto &v : events) {
        const auto e=v.toObject();
        if (e["state"]!=1 || e["task"].toString().isEmpty()) continue;
        dispatched.insert(e["task"].toString());
        nodes.insert(e["task"].toString(),e["node"].toString());
    }
    for (const auto &v : root["bindings"].toArray()) {
        const auto b=v.toObject();
        if (b["project"]==run["project"]) sessions.insert(b["id"].toString(),b["session"].toString());
    }
    QHash<QString,QSet<QString>> selected;
    QHash<QString,QJsonObject> tasks;
    for (const auto &v : root["tasks"].toArray()) {
        const auto t=v.toObject();
        const auto id=t["id"].toString();
        if (t["workflow"]!=run["id"] || t["project"]!=run["project"] || !dispatched.contains(id)) continue;
        tasks.insert(id,t);
        const auto session=sessions.value(t["binding"].toString());
        if (session.isEmpty()) continue;
        auto attempts=t["checkpoints"].toArray();
        attempts.append(t);
        for (const auto &attempt : attempts) {
            const auto key=attempt.toObject()["run"].toString();
            if (!key.isEmpty()) selected[session].insert(key);
        }
    }
    QHash<QString,QHash<QString,QVariantMap>> metrics;
    for (auto it=selected.cbegin(); it!=selected.cend(); ++it)
        metrics[it.key()]=agent->teamRunMetrics(it.key(),it.value());
    auto time=[](const QJsonValue &v){return QDateTime::fromString(v.toString(),Qt::ISODateWithMs);};
    const auto start=time(run["createdAt"]), end=time(run["updatedAt"]);
    qint64 longest=-1, queueMax=-1, approval=0, tools=0;
    int repairs=0, missing=0, faults=0, retries=0, unknown=0, passed=0, human=0;
    QString slow, queued;
    QHash<QString,QDateTime> gates;
    for (const auto &v : events) {
        const auto e=v.toObject();
        const auto node=e["node"].toString();
        const auto n=find(graph,"nodes",node);
        if (n["kind"]==5 && n["purpose"]!=int(delivery::ApprovalPurpose::Automatic)) {
            if (e["state"]==2) gates.insert(node,time(e["at"]));
            if (gates.contains(node) && (e["state"]==4 || e["state"]==5)) {
                approval+=qMax<qint64>(0,gates.take(node).msecsTo(time(e["at"])));
                ++human;
            }
        }
        if (e["task"].toString().isEmpty()) continue;
        const auto t=tasks.value(e["task"].toString());
        if (e["state"]==4) {
            const auto decision=delivery::receipt(t)["decision"].toInt();
            if (decision==int(VerificationDecision::Rework) && e.contains("target") && e["target"]!=node) ++repairs;
            if (decision==int(VerificationDecision::Passed) && !e.contains("target") && delivery::verifier(graph,node)) ++passed;
        }
    }
    for (const auto &t : tasks) {
        const auto node=nodes.value(t["id"].toString());
        const auto created=time(t["createdAt"]), started=time(t["startedAt"]), finished=time(t["updatedAt"]);
        if (created.isValid() && finished.isValid() && created.msecsTo(finished)>longest) {
            longest=created.msecsTo(finished);
            slow=node;
        }
        auto attempts=t["checkpoints"].toArray();
        retries+=int(attempts.size());
        const auto queuedAt=attempts.isEmpty()?created:time(attempts.last().toObject()["updatedAt"]);
        // 人工核对期间不在调度队列内。优先使用派发时记录的实际等待。
        const auto wait = t["scheduling"].toObject()["waitMs"].toInteger(
            attempts.isEmpty() && queuedAt.isValid() && started.isValid() ? queuedAt.msecsTo(started) : -1);
        if (wait>queueMax) {
            queueMax=wait;
            queued=node;
        }
        // 需求和设计的 decision=3 表示需业务澄清，不能计作技术缺证。
        if (delivery::verifier(graph,node) && delivery::receipt(t)["decision"]==int(VerificationDecision::Missing)) ++missing;
        attempts.append(t);
        for (const auto &v : attempts) {
            const auto attempt=v.toObject();
            const auto state=attempt["state"].toInt();
            if (state==5 || state==7 || state==8) ++faults;
            if (attempt["run"].toString().isEmpty()) continue;
            const auto report=metrics.value(sessions.value(t["binding"].toString())).value(attempt["run"].toString());
            // 旧版没有工具等待计时，缺失不能折算成零秒。
            if (!report.contains("approvalMs") || report.value("dispatch").toString()!=attempt["dispatch"].toString()) ++unknown;
            else tools+=report.value("approvalMs").toLongLong();
        }
    }
    return {{"elapsedMs",start.isValid() && end.isValid()?start.msecsTo(end):qint64(-1)},
            {"tasks",int(tasks.size())},{"reworks",repairs},{"missingReports",missing},{"failures",faults},
            {"retries",retries},{"acceptedReviews",passed},{"humanDecisions",human},{"humanWaitMs",approval},
            {"toolWaitMs",tools},{"missingTiming",unknown},{"longestNode",slow},{"longestMs",longest},
            {"queueNode",queued},{"maxQueueMs",queueMax},{"externalInterventions",-1}};
}
} // namespace exagent::teams::orchestration
