#include "requirement_flow.h"
#include "plugins/team_directory/orchestration/delivery/delivery_evidence.h"
#include "plugins/team_directory/orchestration/delivery/requirement_acceptance.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "domain/ipc/protocol.h"
#include <QJsonDocument>
#include <QRegularExpression>
#include <QSet>
#include <QUuid>
namespace exagent::teams::orchestration {
namespace {
using runtime_detail::find;
bool text(const QJsonValue &v, int limit) {
    return v.isString() && !v.toString().trimmed().isEmpty() && v.toString().size() <= limit &&
           !v.toString().contains(QChar::Null);
}
int arrayIndex(const QJsonArray &a, const QJsonValue &v) {
    for (qsizetype i = 0; i < a.size(); ++i)
        if (a[i] == v)
            return int(i);
    return -1;
}
bool uuid(const QJsonValue &v) {
    return v.isString() && !QUuid(v.toString()).isNull() &&
           QUuid(v.toString()).toString(QUuid::WithoutBraces) == v;
}
QJsonObject object(QString source, QString *error) {
    if (source.size() > 65536) {
        *error = QStringLiteral("需求流程输出超过64K字符。");
        return {};
    }
    source = source.trimmed();
    if (source.startsWith("```json\n") && source.endsWith("\n```"))
        source = source.mid(8, source.size() - 12);
    QJsonParseError parse;
    const auto d = QJsonDocument::fromJson(source.toUtf8(), &parse);
    if (parse.error != QJsonParseError::NoError || !d.isObject()) {
        *error = QStringLiteral("需求流程输出必须是完整JSON对象。");
        return {};
    }
    return d.object();
}
} // namespace
QJsonObject requirementVerdict(const QString &source, bool scored, QString *error) {
    const auto r = object(source, error);
    // 仅退回时允许模型提出局部新方案，不允许改变执行人、依赖、权限或验收门槛。
    const bool adjusted=!scored && r["decision"]==2 && r.contains("replan");
    const auto plan=r["replan"].toObject();
    const bool verified=!scored && r["decision"]==1 && validEvidence(r["evidence"]);
    // 仅验证阶段允许缺证回执，评分审核不能通过此分支绕过门槛。
    const bool gap = !scored && r["decision"] == int(VerificationDecision::Missing) && ipc::integer(r["need"], int(EvidenceNeed::File), int(EvidenceNeed::Execution));
    const bool targeted = plan.size() == 4 && uuid(plan["target"]);
    if ((adjusted && ((!targeted && plan.size()!=3) || !text(plan["cause"],512) || !text(plan["action"],1024) || !text(plan["verify"],512)))
        || r.size() != ((scored || adjusted || verified || gap) ? 4 : 3) || r["version"] != 1 || !ipc::integer(r["decision"], 1, gap ? int(VerificationDecision::Missing) : int(VerificationDecision::Rework)) ||
        !text(r["summary"], 4096) || (scored && !ipc::integer(r["score"], 0, 100))) {
        if (error->isEmpty())
            *error = QStringLiteral("评审或验证结果格式无效，未自动放行。");
        return {};
    }
    return r;
}
QJsonArray requirementBreakdown(const QString &source, QString *error) {
    const auto r = object(source, error);
    const auto tasks = r["tasks"].toArray();
    if (r.size() != 2 || r["version"] != 1 || !r["tasks"].isArray() || tasks.isEmpty() || tasks.size() > 12) {
        if (error->isEmpty())
            *error = QStringLiteral("需求拆解须包含1到12项任务。");
        return {};
    }
    static const QRegularExpression pattern("^[A-Za-z][A-Za-z0-9_-]{0,31}$");
    QSet<QString> keys;
    for (const auto &v : tasks) {
        const auto t = v.toObject();
        const auto key = t["key"].toString();
        if (t.size() != 4 || !text(t["key"], 32) || !pattern.match(key).hasMatch() || keys.contains(key) ||
            !text(t["title"], 120) || !text(t["prompt"], 2048) || !t["dependencies"].isArray()) {
            *error = QStringLiteral("需求拆解的任务字段无效或重复。");
            return {};
        }
        keys.insert(key);
    }
    for (const auto &v : tasks) {
        const auto t = v.toObject();
        QSet<QString> seen;
        for (const auto &d : t["dependencies"].toArray()) {
            if (!d.isString() || !keys.contains(d.toString()) || d == t["key"] ||
                seen.contains(d.toString())) {
                *error = QStringLiteral("需求拆解包含无效依赖。");
                return {};
            }
            seen.insert(d.toString());
        }
    }
    QJsonArray ordered;
    QSet<QString> done;
    while (ordered.size() < tasks.size()) {
        bool progress = false;
        for (const auto &v : tasks) {
            const auto t = v.toObject();
            if (done.contains(t["key"].toString()))
                continue;
            bool ready = true;
            for (const auto &d : t["dependencies"].toArray())
                if (!done.contains(d.toString()))
                    ready = false;
            if (ready) {
                ordered.append(t);
                done.insert(t["key"].toString());
                progress = true;
            }
        }
        if (!progress) {
            *error = QStringLiteral("需求拆解依赖形成循环。");
            return {};
        }
    }
    return ordered;
}
QJsonArray requirementFlowWorkflows(const QJsonObject &flow) {
    auto all = flow["planning"].toArray();
    for (const auto &v : flow["jobs"].toArray())
        for (const auto &w : v.toObject()["attempts"].toArray())
            all.append(w);
    for (const auto &v : flow["acceptance"].toArray()) all.append(v.toObject()["workflow"]);
    return all;
}
bool validRequirementFlows(const QJsonObject &root) {
    if (!root.contains("requirementFlows"))
        return true;
    if ((root["version"] != 4 && root["version"] != 5) || !root["requirementFlows"].isArray() ||
        root["requirementFlows"].toArray().size() > 64)
        return false;
    QSet<QString> ids, claimed, versions;
    for (const auto &v : root["requirementFlows"].toArray()) {
        const auto f = v.toObject();
        const auto parent = find(root, "requirements", f["requirement"].toString());
        const auto identity = f["requirement"].toString() + ":" + QString::number(f["revision"].toInt());
        if(f.contains("pendingDispatch")) {
            const auto dispatch=f["pendingDispatch"];
            if(f["state"]!=int(RequirementFlowState::Blocked) || !uuid(dispatch) || !f["planning"].isArray() || f["planning"].toArray().isEmpty())return false;
            bool matched=false;
            for(auto v:root["tasks"].toArray()){
                const auto task=v.toObject();
                if(task["dispatch"]!=dispatch)continue;
                const auto w=task["workflow"];
                matched=w==f["planning"].toArray().last();
                for(auto j:f["jobs"].toArray()){
                    const auto a=j.toObject()["attempts"].toArray();
                    if(!a.isEmpty() && w==a.last())matched=true;
                }
                const auto rounds=f["acceptance"].toArray();
                if(!rounds.isEmpty() && rounds.last().toObject()["workflow"]==w)matched=true;
                break;
            }
            if(!matched)return false;
        }
        if (f.size() != (f.contains("acceptance") ? 13 : 12)+(f.contains("pendingDispatch")?1:0) || !validAcceptanceRounds(root, f) || !uuid(f["id"]) || ids.contains(f["id"].toString()) ||
            versions.contains(identity) || parent.isEmpty() ||
            !ipc::integer(f["revision"], 1, parent["versions"].toArray().size()) ||
            !f["bindings"].isArray() || f["bindings"].toArray().size() != 4 ||
            !ipc::integer(f["minScore"], 1, 100) || !ipc::integer(f["maxRounds"], 1, 3) ||
            !ipc::integer(f["state"], 0, 5) || !ipc::integer(f["deliveryConsent"], 0, 1) ||
            !f["detail"].isString() || f["detail"].toString().size() > 1024 || !f["planning"].isArray() ||
            f["planning"].toArray().isEmpty() || f["planning"].toArray().size() > f["maxRounds"].toInt() ||
            !f["jobs"].isArray() || f["jobs"].toArray().size() > 12 || !text(f["createdAt"], 64))
            return false;
        ids.insert(f["id"].toString());
        versions.insert(identity);
        QSet<QString> assignments;
        QString team, workspace;
        for (const auto &b : f["bindings"].toArray()) {
            const auto binding = find(root, "bindings", b.toString());
            if (binding.isEmpty() || binding["project"] != parent["project"] ||
                assignments.contains(binding["assignment"].toString()))
                return false;
            assignments.insert(binding["assignment"].toString());
            // 团队由执行任务校验；绑定在同一项目工作区，禁止跨范围派发。
            if (workspace.isEmpty())
                workspace = binding["workspace"].toString();
            else if (workspace != binding["workspace"].toString())
                return false;
        }
        QSet<QString> jobKeys;
        for (const auto &j : f["jobs"].toArray()) {
            const auto job = j.toObject();
            if (job.size() != 5 || !text(job["key"], 32) || jobKeys.contains(job["key"].toString()) ||
                !text(job["title"], 120) || !text(job["prompt"], 2048) || !job["dependencies"].isArray() ||
                !job["attempts"].isArray() || job["attempts"].toArray().isEmpty() ||
                job["attempts"].toArray().size() > f["maxRounds"].toInt())
                return false;
            for (const auto &d : job["dependencies"].toArray())
                if (!jobKeys.contains(d.toString()))
                    return false;
            jobKeys.insert(job["key"].toString());
        }
        for (const auto &w : requirementFlowWorkflows(f)) {
            const bool planning = f["planning"].toArray().contains(w);
            int acceptanceIndex = -1;
            const auto acceptance = f["acceptance"].toArray();
            for (qsizetype i = 0; i < acceptance.size(); ++i)
                if (acceptance[i].toObject()["workflow"] == w) acceptanceIndex = int(i);
            const bool finalReview = acceptanceIndex >= 0;
            QJsonObject job;
            int attempt = -1;
            if (!planning)
                for (const auto &j : f["jobs"].toArray())
                    if (j.toObject()["attempts"].toArray().contains(w)) {
                        job = j.toObject();
                        attempt = arrayIndex(job["attempts"].toArray(), w);
                        break;
                    }
            const auto key = finalReview ? "acceptance:" + QString::number(acceptanceIndex) : planning ? "planning:" + QString::number(arrayIndex(f["planning"].toArray(), w))
                                      : "delivery:" + job["key"].toString() + ":" + QString::number(attempt);
            if (QUuid::createUuidV5(QUuid(f["id"].toString()), key.toUtf8()).toString(QUuid::WithoutBraces) !=
                w)
                return false;
            bool logicalFound = false;
            for (const auto &p : root["projectTasks"].toArray())
                if (p.toObject()["workflows"].toArray().contains(w)) {
                    logicalFound = true;
                    const auto logical = p.toObject();
                    if (planning || finalReview || logical["id"] != job["attempts"].toArray().first() ||
                        logical["workflows"] != job["attempts"] ||
                        logical["current"] != job["attempts"].toArray().last() ||
                        logical["requirement"] != f["requirement"] ||
                        logical["requirementVersion"] != f["revision"])
                        return false;
                }
            if (!planning && !finalReview && !logicalFound)
                return false;
            for (const auto &p : root["replanning"].toArray()) {
                const auto policy = p.toObject();
                if (policy["id"] == w)
                    return false;
                for (const auto &r : policy["rounds"].toArray()) {
                    const auto round = r.toObject();
                    if (round["source"] == w || round["workflow"] == w ||
                        find(root, "tasks", round["planningTask"].toString())["workflow"] == w)
                        return false;
                }
            }
            if (!uuid(w) || claimed.contains(w.toString()))
                return false;
            claimed.insert(w.toString());
            int count = 0;
            QSet<QString> stageKeys;
            for (const auto &entry : root["tasks"].toArray()) {
                const auto t = entry.toObject();
                if (t["workflow"] != w)
                    continue;
                ++count;
                if (t["project"] != parent["project"] || t["workspace"] != workspace || !f["bindings"].toArray().contains(t["binding"]))
                    return false;
                const auto stage = t["plan"].toObject()["key"].toString();
                if(stageKeys.contains(stage))return false;
                stageKeys.insert(stage);
                int role = -1;
                if (finalReview)
                    role = stage == "acceptance" ? 3 : -1;
                else if (planning)
                    role = stage == "analysis" || stage == "decomposition" ? 0 : stage == "review" ? 1 : -1;
                else
                    role = stage == "development" ? 2 : stage == "validation" ? 3 : -1;
                if (role < 0 || t["binding"] != f["bindings"].toArray()[role] ||
                    t["kind"] != (planning && role == 1 ? 2 : 1))
                    return false;
                if (team.isEmpty())
                    team = t["team"].toString();
                else if (team != t["team"].toString())
                    return false;
            }
            if (count != (finalReview ? 1 : planning ? 3 : 2))
                return false;
        }
    }
    return true;
}
QHash<QString, int> requirementWorkflowStates(const QJsonObject &root) {
    QHash<QString, int> states;
    QHash<QString, bool> passed;
    // 每次调度一次建立验证索引，避免按流程、批次和依赖反复扫描整个账本。
    for (const auto &v : root["tasks"].toArray()) {
        const auto task = v.toObject();
        if (task["plan"].toObject()["key"] != "validation")
            continue;
        QString error;
        passed[task["workflow"].toString()] =
            task["state"] == 4 &&
            requirementVerdict(task["result"].toString(), false, &error)["decision"] == 1;
    }
    for (const auto &v : root["requirementFlows"].toArray()) {
        const auto flow = v.toObject();
        const int state = flow["state"].toInt();
        const int base = state == int(RequirementFlowState::Cancelled) ? 2
                         : state == int(RequirementFlowState::Active)  ? 0
                                                                       : 1;
        const auto planning = flow["planning"].toArray();
        for (const auto &w : planning)
            states[w.toString()] = w == planning.last() ? base : 2;
        const auto acceptance = flow["acceptance"].toArray();
        for (const auto &round : acceptance)
            states[round.toObject()["workflow"].toString()] = round == acceptance.last() ? base : 2;
        QHash<QString, bool> jobsPassed;
        for (const auto &j : flow["jobs"].toArray()) {
            const auto job = j.toObject();
            jobsPassed[job["key"].toString()] = passed.value(job["attempts"].toArray().last().toString());
        }
        for (const auto &j : flow["jobs"].toArray()) {
            const auto job = j.toObject();
            int control = base;
            if (control == 0) {
                if (flow["deliveryConsent"] != 1)
                    control = 1;
                for (const auto &d : job["dependencies"].toArray())
                    if (!jobsPassed.value(d.toString()))
                        control = 1;
            }
            const auto attempts = job["attempts"].toArray();
            for (const auto &w : attempts)
                states[w.toString()] = w == attempts.last() ? control : 2;
        }
    }
    return states;
}
} // namespace exagent::teams::orchestration
