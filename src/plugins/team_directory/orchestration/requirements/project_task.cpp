#include "project_task.h"
#include "../workflow_control.h"
#include "../work_plan.h"
#include "runtime/workflow/graph_history.h"
#include "requirement_flow.h"
#include "plugins/team_directory/team_runtime.h"
#include "plugins/team_directory/runtime_helpers.h"
#include <QJsonArray>
#include <QMap>
#include <QSet>
#include <QUuid>
namespace exagent::teams::orchestration {
namespace {
bool canonical(const QJsonValue &value) {
    return value.isString() && !QUuid(value.toString()).isNull() &&
           QUuid(value.toString()).toString(QUuid::WithoutBraces) == value.toString();
}
constexpr int projectTaskLimit = 256;
// 仅豁免与已完整收尾流程一一对应的项目任务。手工整理、混合工作流及待核对任务仍占活动额度。
qsizetype projectTaskCount(const QJsonObject &root, bool reserve) {
    const auto rows = root["projectTasks"].toArray();
    const auto runs = root["graphRuns"].toArray();
    if (rows.size() + (reserve ? runs.size() : 0) < projectTaskLimit)
        return rows.size() + (reserve ? runs.size() : 0);
    const auto closed = closedGraphIds(root);
    QSet<QString> pending;
    if (reserve) {
        for (const auto &value : runs) {
            const auto id = value.toObject()["id"].toString();
            if (!closed.contains(id)) pending.insert(id);
        }
    }
    qsizetype count = rows.size();
    for (const auto &value : rows) {
        const auto row = value.toObject();
        const auto id = row["id"].toString();
        const auto workflows = row["workflows"].toArray();
        // 混合记录本身占一个名额，但已归属的同名流程不再另算预留。
        if (workflows.contains(id)) pending.remove(id);
        if (workflows.size() == 1 && workflows.first() == id && closed.contains(id)) --count;
    }
    return count + pending.size();
}

// 串行与并行必经节点各需一次建档。条件和循环不预测路径，只为当前可执行步骤核算。
// 已经派发的节点无需再预留，返工、补证等动态步骤在实际出现时重新竞争名额。
qsizetype minimumTasks(const QJsonObject &graph, const QJsonArray &history, bool localWeb) {
    QHash<QString,int> pending;
    qsizetype total = 0;
    for (const auto &v : graph["nodes"].toArray()) {
        const auto n = v.toObject();
        const auto kind = GraphNodeKind(n["kind"].toInt());
        if (kind == GraphNodeKind::Condition || kind == GraphNodeKind::Loop) return history.isEmpty() ? 1 : 0;
        if (kind != GraphNodeKind::Employee) continue;
        // 开发拆分与实施、浏览器操作计划与独立验收分别建档，不能只数图上的节点。
        const bool plan = workPlan::enabled(n) ||
            (localWeb && deliveryPlan::stage(n) == deliveryPlan::Stage::Acceptance);
        const int count = plan ? 2 : 1;
        pending.insert(n["id"].toString(),count);
        total += count;
    }
    for (const auto &v : history) {
        const auto event = v.toObject();
        if (event["state"] != int(GraphTokenState::Task) || event.contains("part")) continue;
        auto it = pending.find(event["node"].toString());
        if (it != pending.end() && it.value() > 0) {
            --it.value();
            --total;
        }
    }
    return total;
}
}

// 专项按交付、独立复审两步预留。进入拆分后使用实际令牌，已交付项不再重复扣减。
qsizetype minimumRemaining(const QJsonObject &run) {
    const auto graph=run["graph"].toObject();
    const auto history=run["history"].toArray();
    auto total=minimumTasks(graph,history,run.contains("localWeb"));
    if (!run.contains("phases")) return total;
    const auto tokens=run["tokens"].toArray();
    // 主图只预算一次拆分与一次集成。后续模块各自占用一次拆分、两次交付与两次复审。
    const int modules=run["phases"].toArray().size();
    if (run["stagePolicy"]==1 && modules>4) {
        int started=0;
        const auto node=workPlan::stageId(graph,deliveryPlan::Stage::Development);
        for (const auto &v:history) {
            const auto event=v.toObject();
            if (event["state"]==int(GraphTokenState::Task) && event["node"]==node) ++started;
        }
        total+=5*qMax(0,modules-started)-(started==0?1:0)+(started>=2 && started<=modules?1:0);
        if (started && started<=modules && !tokens.isEmpty() &&
            tokens.first().toObject()["state"]==int(GraphTokenState::Task)) total+=4;
        if (tokens.size()<=1) return total;
    }
    if (tokens.size()>1) {
        for (const auto &v:tokens) {
            const auto t=v.toObject();
            if (!t.contains("part") || t["state"]==int(GraphTokenState::Complete)) continue;
            const auto node=runtime_detail::find(graph,"nodes",t["node"].toString());
            const auto review=deliveryPlan::review(deliveryPlan::stage(node));
            total+=(review?1:2)-(t["state"]==int(GraphTokenState::Task)?1:0);
        }
        return total;
    }
    int dev=0;
    const auto id=workPlan::stageId(graph,deliveryPlan::Stage::Development);
    for (const auto &v:history) {
        const auto event=v.toObject();
        if (event["state"]==int(GraphTokenState::Task) && event["node"]==id) ++dev;
        if (event.contains("part")) return total;
    }
    return total+(dev<2?2*run["phases"].toArray().size():0);
}

// 临近上限时按原登记顺序为能连续推进的批次留出余额，避免两批各抢一半、都无法收尾。
// 每次从同一修订重算，暂停、取消和完成后无需额外清理预留记录。
QSet<QString> waitingForTaskCapacity(const QJsonObject &root) {
    QSet<QString> waiting;
    if (root["tasks"].toArray().size() <= ActiveTaskLimit - TaskReservationWindow) return waiting;
    auto room = ActiveTaskLimit - activeRecordCount(root, "tasks", "workflow");
    if (room >= TaskReservationWindow) return waiting;
    for (const auto &v : root["graphRuns"].toArray()) {
        const auto run = v.toObject();
        if (run["state"] != int(GraphRunState::Running)) continue;
        const auto graph = run["graph"].toObject();
        QSet<QString> employees;
        for (const auto &row : graph["nodes"].toArray()) {
            const auto n = row.toObject();
            if (n["kind"] == int(GraphNodeKind::Employee)) employees.insert(n["id"].toString());
        }
        qsizetype ready = 0;
        bool advancing = false;
        for (const auto &row : run["tokens"].toArray()) {
            const auto t = row.toObject();
            if (t.contains("wait")) continue;
            if (t["state"] == int(GraphTokenState::Task)) advancing = true;
            if (t["state"] != int(GraphTokenState::Ready)) continue;
            advancing = true;
            const auto frames = t["frames"].toArray();
            // 抵达汇合点的各分支只合并上下文，后续员工任务由父令牌统一创建一次。
            if (!frames.isEmpty() &&
                run["forks"].toObject()[frames.last().toObject()["id"].toString()].toObject()["join"] == t["node"])
                continue;
            if (employees.contains(t["node"].toString())) ++ready;
        }
        if (!advancing) continue;
        const auto needed = qMax(ready,minimumRemaining(run));
        if (needed <= room) room -= needed;
        else if (ready) waiting.insert(run["id"].toString());
    }
    return waiting;
}

QString graphIdentityIssue(const QJsonObject &root, const QString &id) {
    // 手工任务也可指定 workflow，不能让后来的正式批次接管旧任务的状态与依赖。
    if (!runtime_detail::find(root,"graphRuns",id).isEmpty())
        return QStringLiteral("该运行批次已存在，请核对原记录。");
    if (!runtime_detail::find(root,"projectTasks",id).isEmpty())
        return QStringLiteral("运行批次标识已由项目任务占用，未启动。");
    for (const auto &entry : root["tasks"].toArray())
        if (entry.toObject()["workflow"] == id)
            return QStringLiteral("运行批次标识已由已有任务占用，未启动。");
    return {};
}
QString graphCapacityIssue(const QJsonObject &root, const QJsonObject &graph, bool localWeb) {
    // 预览和正式启动共用容量口径，首个任务尚未入账的在途图也要预占名额。
    const auto active=activeGraphCount(root);
    if (active>=StoredGraphLimit) return QStringLiteral("执行与签收等待名额已满，请先核对待签收批次。");
    if (active>=ActiveGraphLimit && active-awaitingSignatures(root)>=ActiveGraphLimit)
        return QStringLiteral("活动流程已达64项，请先核对或结束未完成批次。");
    if (controlSlotsFull(root))
        return QStringLiteral("活动批次控制记录已达上限，请先核对尚未收尾的批次，未启动新流程。");
    const auto required = qMax(qsizetype(1), minimumTasks(graph, {}, localWeb));
    if (required > GraphTaskLimit)
        return QStringLiteral("流程必需任务至少 %1 项，超过单批次64项上限，请拆分流程。").arg(required);
    if (root["tasks"].toArray().size() > ActiveTaskLimit - required) {
        const auto room = ActiveTaskLimit - activeRecordCount(root, "tasks", "workflow");
        if (room < required)
            return QStringLiteral("活动任务名额剩余 %1 项，本流程至少需要 %2 项，未启动新流程。").arg(room).arg(required);
    }
    if (projectTaskCount(root, true) >= projectTaskLimit)
        return QStringLiteral("活动项目任务已达上限，请先核对在途流程或整理项目任务，未启动新批次。");
    return {};
}
bool validProjectTasks(const QJsonObject &root) {
    if (!root.contains("projectTasks")) return true;
    if (!root["projectTasks"].isArray() || (root["projectTasks"].toArray().size() > projectTaskLimit &&
        projectTaskCount(root, false) > projectTaskLimit)) return false;
    QMap<QString, QPair<QString, QString>> scopes;
    for (const auto &value : root["tasks"].toArray()) {
        const auto task = value.toObject();
        const auto scope = qMakePair(task["project"].toString(), task["team"].toString());
        if (scopes.contains(task["workflow"].toString()) && scopes.value(task["workflow"].toString()) != scope) return false;
        scopes.insert(task["workflow"].toString(), scope);
    }
    QSet<QString> ids, claimed;
    for (const auto &value : root["projectTasks"].toArray()) {
        const auto row = value.toObject();
        const QSet<QString> fields{"id", "name", "project", "team", "workflows", "current", "requirement", "requirementVersion"};
        if (row.size() != 6 && row.size() != 8) return false;
        if (row.contains("requirement") != row.contains("requirementVersion")) return false;
        for (auto it = row.begin(); it != row.end(); ++it) if (!fields.contains(it.key())) return false;
        const auto name = row["name"].toString();
        if (!canonical(row["id"]) || ids.contains(row["id"].toString()) || !row["name"].isString() ||
            name.trimmed().isEmpty() || name.size() > 120 || name.contains(QChar::Null) ||
            !row["project"].isString() || !canonical(row["team"]) || !canonical(row["current"]) ||
            !row["workflows"].isArray()) return false;
        ids.insert(row["id"].toString());
        const auto workflows = row["workflows"].toArray();
        if (workflows.isEmpty() || workflows.size() > 64 || !workflows.contains(row["current"])) return false;
        for (const auto &workflow : workflows) {
            const auto id = workflow.toString();
            if (!canonical(workflow) || claimed.contains(id) || !scopes.contains(id) ||
                scopes.value(id) != qMakePair(row["project"].toString(), row["team"].toString())) return false;
            claimed.insert(id);
        }
    }
    return true;
}
QSet<QString> relatedProjectWorkflows(const QJsonObject &root, const QJsonArray &workflows) {
    QSet<QString> related;
    QMap<QString, QString> batches;
    for (const auto &v : workflows) related.insert(v.toString());
    for (const auto &v : root["tasks"].toArray()) batches[v.toObject()["id"].toString()] = v.toObject()["workflow"].toString();
    bool changed = true;
    while (changed) {
        changed = false;
        for (const auto &v : root["replanning"].toArray()) {
            const auto policy = v.toObject();
            QSet<QString> chain{policy["id"].toString()};
            for (const auto &r : policy["rounds"].toArray()) {
                const auto round = r.toObject();
                chain.insert(round["source"].toString()); chain.insert(round["workflow"].toString());
                chain.insert(batches.value(round["planningTask"].toString()));
            }
            chain.remove(QString{});
            if (!chain.intersects(related)) continue;
            for (const auto &id : chain) if (!related.contains(id)) { related.insert(id); changed = true; }
        }
    }
    return related;
}
bool organizeProjectTask(QJsonObject &root, const QJsonObject &input, QString *error) {
    auto record = input;
    auto rows = root["projectTasks"].toArray();
    QJsonObject priorRecord;
    bool found = false;
    bool previouslyLinked = false;
    for (qsizetype i = 0; i < rows.size(); ++i) if (rows[i].toObject()["id"] == record["id"]) {
        // 任务身份固定归属；整理不能换项目、团队或丢弃原执行历史。
        const auto previous = rows[i].toObject();priorRecord=previous;
        if (previous["project"] != record["project"] || previous["team"] != record["team"] ||
            (previous.contains("requirement") && (previous["requirement"] != record["requirement"] || previous["requirementVersion"] != record["requirementVersion"]))) {
            *error = QStringLiteral("项目任务归属不能变更。"); return false;
        }
        for (const auto &id : previous["workflows"].toArray()) if (!record["workflows"].toArray().contains(id)) {
            *error = QStringLiteral("整理任务不能移除已有执行历史。"); return false;
        }
        previouslyLinked = previous.contains("requirement");
        found = true; break;
    }
    // 已验收版本的交付集合冻结；新增工作必须先产生新需求版本。
    // 只读可选集合不能使用非 const 下标，避免给旧账本插入 null 导致格式校验失败。
    for(const auto &v:root.value("requirementFlows").toArray()) {
        const auto flow=v.toObject();
        if(flow["state"]==int(RequirementFlowState::Complete) && record.contains("requirement") && flow["requirement"]==record["requirement"] && flow["revision"]==record["requirementVersion"] &&
            (!previouslyLinked || priorRecord.isEmpty() || priorRecord["requirement"]!=record["requirement"] || priorRecord["requirementVersion"]!=record["requirementVersion"] || priorRecord["workflows"]!=record["workflows"] || priorRecord["current"]!=record["current"])) {
            *error=QStringLiteral("需求版本已完成验收，请先创建新版需求再新增任务。");return false;
        }
    }
    // 旧自动返工已有明确来源链，整理时补齐历史；不凭标题猜测，也不关联尚未生成的目标。
    QSet<QString> existing;
    for (const auto &v : root["tasks"].toArray()) existing.insert(v.toObject()["workflow"].toString());
    auto workflows = record["workflows"].toArray();
    auto related = relatedProjectWorkflows(root, workflows).values(); related.sort();
    for (const auto &id : related) if (existing.contains(id) && !workflows.contains(id)) workflows.append(id);
    // 在补齐自动返工来源链后检查全部批次，所有入口共用同一规则。
    if (!previouslyLinked && record.contains("requirement")) {
        for (const auto &v : root["tasks"].toArray()) {
            const auto step=v.toObject();
            if (workflows.contains(step["workflow"]) &&
                (step["state"] == 1 || step["state"] == 2 || step["state"] == 3 || step["state"] == 7)) {
                *error=QStringLiteral("任务正在排队、运行或等待核对，不能修改需求归属。"); return false;
            }
        }
    }
    record["workflows"] = workflows;
    if (!found) rows.append(record);
    else for (qsizetype i = 0; i < rows.size(); ++i) if (rows[i].toObject()["id"] == record["id"]) { rows[i] = record; break; }
    auto candidate = root; candidate["projectTasks"] = rows;
    // 首个任务建档前，手工整理不能抢走在途流程的标识和名额。兼容已超额账本的等额整理。
    if (!found && !workflows.contains(record["id"])) {
        for (const auto &v : root.value("graphRuns").toArray()) {
            if (v.toObject()["id"] != record["id"]) continue;
            *error = QStringLiteral("项目任务标识已由流程占用，请使用其他标识。");
            return false;
        }
    }
    const auto used = projectTaskCount(candidate, true);
    if (used > projectTaskLimit && used > projectTaskCount(root, true)) {
        *error = QStringLiteral("活动项目任务已达上限，已为在途流程预留名额，请先核对或结束未完成批次。");
        return false;
    }
    if (!validProjectTasks(candidate)) {
        *error = QStringLiteral("项目任务记录无效，执行批次必须唯一归属同一项目和团队。"); return false;
    }
    root["version"] = qMax(2, root["version"].toInt());
    root["projectTasks"] = rows;
    return true;
}
bool inheritProjectTask(QJsonObject &root, const QString &source, const QString &workflow, bool current, QString *error) {
    QJsonObject record;
    for (const auto &v : root["projectTasks"].toArray())
        if (v.toObject()["workflows"].toArray().contains(source)) { record = v.toObject(); break; }
    if (record.isEmpty()) {
        for (const auto &v : root["tasks"].toArray()) {
            const auto task = v.toObject();
            if (task["workflow"] != source) continue;
            const auto goal = task["plan"].toObject()["goal"].toString(task["title"].toString());
            record = {{"id", source}, {"name", goal.trimmed().section('\n',0,0).left(120)},
                      {"project", task["project"]}, {"team", task["team"]},
                      {"workflows", QJsonArray{source}}, {"current", source}};
            break;
        }
    }
    if (record.isEmpty()) { *error = QStringLiteral("原任务不存在，不能继承执行归属。"); return false; }
    auto workflows = record["workflows"].toArray();
    if (!workflows.contains(workflow)) workflows.append(workflow);
    record["workflows"] = workflows;
    if (current) record["current"] = workflow;
    return organizeProjectTask(root, record, error);
}
}

namespace exagent::teams {
QVariantMap TeamRuntime::taskError(const QString &id) const {
    const auto task = runtime_detail::find(m_data, "tasks", id);
    if (task.isEmpty() || (task["state"] != 5 && task["state"] != 7)) return {};
    const auto binding = runtime_detail::find(m_data, "bindings", task["binding"].toString());
    const auto run = task["run"].toString();
    const auto execution = run.isEmpty() ? QVariantMap{} : m_host.chat.agent()->executionInfo(binding["session"].toString(), run);
    const auto detail = execution.value("id").toString() == run && !execution.value("detail").toString().isEmpty()
                            ? execution.value("detail") : task["result"].toVariant();
    return {{"detail", detail},
            {"createdAt", task["startedAt"]}, {"finishedAt", execution.value("finishedAt")}};
}
bool TeamRuntime::organizeTask(const QVariantMap &record) {
    // 仅整理展示归属，不重放输入、不改变原批次状态、权限或审核决定。
    return commit([&](QJsonObject &root, QString *error) {
        return orchestration::organizeProjectTask(root, QJsonObject::fromVariantMap(record), error);
    });
}
}
