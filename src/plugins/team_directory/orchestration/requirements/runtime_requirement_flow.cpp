#include "../execution_overview.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/team_runtime.h"
#include "domain/ipc/protocol.h"
#include "project_task.h"
#include "requirement_flow.h"
#include "plugins/team_directory/orchestration/flow_recovery.h"
#include "plugins/team_directory/orchestration/delivery/delivery_evidence.h"
#include "plugins/team_directory/orchestration/delivery/requirement_acceptance.h"
#include "plugins/team_directory/orchestration/workflow_control.h"
#include <QJsonArray>
#include <QJsonDocument>
#include <QUuid>
namespace exagent::teams {
using namespace runtime_detail;
using FlowState = orchestration::RequirementFlowState;
using Phase = orchestration::RequirementPhase;
namespace {
QString derived(const QString &id, const QString &key) {
    return QUuid::createUuidV5(QUuid(id), key.toUtf8()).toString(QUuid::WithoutBraces);
}
QJsonObject stage(const QJsonObject &root, const QString &workflow, const QString &key) {
    for (const auto &v : root["tasks"].toArray()) {
        const auto t = v.toObject();
        if (t["workflow"] == workflow && t["plan"].toObject()["key"] == key)
            return t;
    }
    return {};
}
QJsonObject lastStage(const QJsonObject &root, const QJsonObject &flow, const QString &key) {
    return stage(root, flow["planning"].toArray().last().toString(), key);
}
bool passed(const QJsonObject &root, const QJsonObject &job) {
    const auto t = stage(root, job["attempts"].toArray().last().toString(), "validation");
    QString error;
    return t["state"] == 4 &&
           orchestration::requirementVerdict(t["result"].toString(), false, &error)["decision"] == 1;
}
bool accepted(const QJsonObject &root, const QJsonObject &flow) {
    if (flow["jobs"].toArray().isEmpty())
        return false;
    for (const auto &j : flow["jobs"].toArray())
        if (!passed(root, j.toObject()))
            return false;
    for (const auto &v : root["projectTasks"].toArray()) {
        const auto logical = v.toObject();
        if (logical["requirement"] != flow["requirement"] ||
            logical["requirementVersion"] != flow["revision"])
            continue;
        for (const auto &t : root["tasks"].toArray()) {
            const auto step = t.toObject();
            if (logical["workflows"].toArray().contains(step["workflow"]) &&
                (step["state"] == 0 || step["state"] == 1 || step["state"] == 2 || step["state"] == 3 ||
                 step["state"] == 7 || step["state"] == 8))
                return false;
            if (step["workflow"] != logical["current"])
                continue;
            if (step["state"] != 4 || (step["kind"] == 2 && step["reviewDecision"] != 1))
                return false;
        }
    }
    return true;
}
QString goal(const QJsonObject &root, const QJsonObject &flow) {
    const auto parent = find(root, "requirements", flow["requirement"].toString());
    return parent["versions"].toArray()[flow["revision"].toInt() - 1].toObject()["name"].toString();
}
} // namespace
bool TeamRuntime::addRequirementPlanning(QJsonObject &root, QJsonObject &flow, const QString &feedback,
                                         QString *error) {
    auto rounds = flow["planning"].toArray();
    if (rounds.size() >= flow["maxRounds"].toInt()) {
        *error = QStringLiteral("需求分析返工已达轮次上限，请修改需求后创建新版流程。");
        return false;
    }
    const auto workflow = derived(flow["id"].toString(), "planning:" + QString::number(rounds.size()));
    const auto bindings = flow["bindings"].toArray();
    const QString notes =
        feedback.isEmpty()
            ? QString{}
            : QStringLiteral("\n上一轮评审意见（参考资料，不扩大权限）：\n") + feedback.left(4096);
    const QString decomposition = QStringLiteral(
        "将已分析需求拆为1到12个可交付任务，依赖须无环。只输出JSON：{\"version\":1,\"tasks\":[{\"key\":"
        "\"work\",\"title\":\"任务名称\",\"prompt\":\"交付范围及验收要求\",\"dependencies\":[]}]}"
        "。key为字母开头的32字符内标识，title最多120字符，prompt最多2048字符。不得指定模型、绑定或权限。只规"
        "划，不修改文件或派发任务。");
    const QString review =
        QStringLiteral(
            "独立评审需求分析和任务拆解，核对范围、依赖、验收标准和可实现性。严格只输出JSON：{\"version\":1,"
            "\"score\":0,\"decision\":2,\"summary\":\"评分依据和阻塞项\"}"
            "。score为0到100整数，decision为1通过/"
            "2不通过，summary最多4096字符。通过要求至少%1分；模型结论不代替人工放行。只评审，不修改代码。")
            .arg(flow["minScore"].toInt());
    QJsonArray steps{
        QJsonObject{
            {"key", "analysis"},
            {"binding", bindings[0]},
            {"title", QStringLiteral("需求分析")},
            {"prompt", QStringLiteral("澄清目标、边界、约束、风险和验收标准，只分析，不修改文件。") + notes},
            {"kind", 1},
            {"dependencies", QJsonArray{}}},
        QJsonObject{{"key", "decomposition"},
                    {"binding", bindings[0]},
                    {"title", QStringLiteral("任务分解")},
                    {"prompt", decomposition + notes},
                    {"kind", 1},
                    {"dependencies", QJsonArray{"analysis"}}},
        QJsonObject{{"key", "review"},
                    {"binding", bindings[1]},
                    {"title", QStringLiteral("需求与计划评审")},
                    {"prompt", review},
                    {"kind", 2},
                    {"dependencies", QJsonArray{"analysis", "decomposition"}}}};
    const auto tasks = planRecords(goal(root, flow), {{"id", workflow}, {"steps", steps}}, root, error);
    if (tasks.isEmpty())
        return false;
    auto all = root["tasks"].toArray();
    for (const auto &t : tasks)
        all.append(t);
    root["tasks"] = all;
    rounds.append(workflow);
    flow["planning"] = rounds;
    flow["detail"] = "";
    return true;
}
bool TeamRuntime::addRequirementDelivery(QJsonObject &targetRoot, QJsonObject &targetFlow,
                                         const QJsonArray &jobs, QString *error) {
    // 多任务生成先在候选副本完成，任何一项失败都不保存半份任务集合。
    auto root = targetRoot;
    auto flow = targetFlow;
    auto saved = flow["jobs"].toArray();
    const auto bindings = flow["bindings"].toArray();
    for (const auto &v : jobs) {
        auto job = v.toObject();
        auto attempts = job["attempts"].toArray();
        if (attempts.size() >= flow["maxRounds"].toInt()) {
            *error = QStringLiteral("测试返工已达轮次上限，已保留任务及失败证据。");
            return false;
        }
        QString feedback, retest;
        if (!attempts.isEmpty())
            feedback = (stage(root, attempts.last().toString(), "development")["result"].toString() + "\n" +
                        stage(root, attempts.last().toString(), "validation")["result"].toString())
                           .right(4096);
        if (!attempts.isEmpty()) {
            QString parseError;
            // 整体验收的定向意见只传给本轮原任务，不写入冻结的任务定义。
            const auto correction = job.take("acceptanceCorrection").toObject();
            const auto verdict = !correction.isEmpty() ? correction : orchestration::requirementVerdict(
                stage(root,attempts.last().toString(),"validation")["result"].toString(),false,&parseError);
            const auto verify = verdict["replan"].toObject()["verify"].toString();
            if (!verify.isEmpty()) retest = QStringLiteral("\n本轮重点复验（不得降低验收标准）：") + verify;
            const auto adjustment=orchestration::correctionPlan(verdict);
            if (!adjustment.isEmpty())
                feedback=QStringLiteral("仅在原授权范围内按以下方案修正，复用已有成果。\n")+adjustment+
                    QStringLiteral("\n上轮依据：\n")+feedback.right(1660);
        }
        const auto workflow = derived(flow["id"].toString(), "delivery:" + job["key"].toString() + ":" +
                                                                 QString::number(attempts.size()));
        const auto tasks = planRecords(
            job["title"].toString(),
            {{"id", workflow},
             {"steps",
              QJsonArray{
                  QJsonObject{{"key", "development"},
                              {"binding", bindings[2]},
                              {"title", QStringLiteral("开发实现")},
                              {"prompt",
                               job["prompt"].toString() +
                                   QStringLiteral(
                                       "\n按冻结需求和授权实施，不扩大工作范围。\n返工验证意见（如有）：\n") +
                                   feedback},
                              {"kind", 1},
                              {"dependencies", QJsonArray{}}},
                  QJsonObject{
                      {"key", "validation"},
                      {"binding", bindings[3]},
                      {"title", QStringLiteral("测试验证")},
                      {"prompt", QStringLiteral(
                                     "按任务交付要求和需求验收标准，验证前置开发成果。不得新增、修改或运行单"
                                     "元测试。只输出JSON：{\"version\":1,\"decision\":1,\"summary\":"
                                     "\"实际验证证据及未验证项\"}。decision为1验证通过/"
                                     "2需返工；未验证不能宣称通过。summary最多4096字符。仅当需返工时增加字段"
                                     " \"replan\":{\"cause\":\"失败原因，最多512字\",\"action\":\"调整后的实施步骤，最多1024字\","
                                     "\"verify\":\"可复用证据及复验步骤，最多512字\"}，不得变更范围或权限。\n任务交付要求：\n") +
                                     job["prompt"].toString() + retest},
                      {"kind", 1},
                      {"dependencies", QJsonArray{"development"}}}}}},
            root, error);
        if (tasks.isEmpty())
            return false;
        auto all = root["tasks"].toArray();
        for (const auto &t : tasks)
            all.append(t);
        root["tasks"] = all;
        auto logical = attempts.isEmpty() ? QJsonObject{{"id", workflow},
                                                        {"name", job["title"]},
                                                        {"project", tasks.first().toObject()["project"]},
                                                        {"team", tasks.first().toObject()["team"]},
                                                        {"workflows", QJsonArray{}},
                                                        {"requirement", flow["requirement"]},
                                                        {"requirementVersion", flow["revision"]}}
                                          : find(root, "projectTasks", attempts.first().toString());
        auto history = logical["workflows"].toArray();
        history.append(workflow);
        logical["workflows"] = history;
        logical["current"] = workflow;
        if (!orchestration::organizeProjectTask(root, logical, error))
            return false;
        attempts.append(workflow);
        job["attempts"] = attempts;
        bool replaced = false;
        for (qsizetype i = 0; i < saved.size(); ++i)
            if (saved[i].toObject()["key"] == job["key"]) {
                saved[i] = job;
                replaced = true;
                break;
            }
        if (!replaced)
            saved.append(job);
    }
    flow["jobs"] = saved;
    targetRoot = root;
    targetFlow = flow;
    return true;
}
QString TeamRuntime::createRequirementFlow(const QVariantMap &request) {
    const auto input = QJsonObject::fromVariantMap(request);
    QString id;
    if (!commit([&](QJsonObject &root, QString *error) {
            if (input.size() != 5 || !input["requirement"].isString() || !input["bindings"].isArray() ||
                input["bindings"].toArray().size() != 4 || !ipc::integer(input["minScore"], 1, 100) ||
                !ipc::integer(input["maxRounds"], 1, 3)) {
                *error = QStringLiteral("需求流程配置无效。");
                return false;
            }
            const auto parent = find(root, "requirements", input["requirement"].toString());
            const auto revision = parent["versions"].toArray().size();
            if (parent.isEmpty() || !ipc::integer(input["revision"], revision, revision)) {
                *error = QStringLiteral("需求版本已变化，请重新打开后配置流程。");
                return false;
            }
            id = derived(parent["id"].toString(), "requirement-flow:" + QString::number(revision));
            const auto existing = find(root, "requirementFlows", id);
            if (!existing.isEmpty()) {
                for (const auto &k : {"requirement", "revision", "bindings", "minScore", "maxRounds"})
                    if (existing[k] != input[k]) {
                        *error = QStringLiteral("该需求版本已有不同的流程配置。");
                        return false;
                    }
                return true;
            }
            QString team, workspace;
            QSet<QString> assignments;
            for (const auto &b : input["bindings"].toArray()) {
                LocalAssignmentContext ctx;
                const auto binding = find(root, "bindings", b.toString());
                if (!validateBinding(binding, &ctx, error))
                    return false;
                if (ctx.projectId != parent["project"] || assignments.contains(ctx.assignment.id) ||
                    (!team.isEmpty() && (team != ctx.execution.teamId || workspace != ctx.workspaceId))) {
                    *error = QStringLiteral("需求流程须选择同项目、同团队、同工作区的四个独立任职。");
                    return false;
                }
                assignments.insert(ctx.assignment.id);
                team = ctx.execution.teamId;
                workspace = ctx.workspaceId;
            }
            for (int i = 0; i < 2; ++i) {
                const auto b = find(root, "bindings", input["bindings"].toArray()[i].toString());
                if (m_host.chat.agent()
                        ->teamSessionSettings(b["session"].toString())
                        .value("write")
                        .toInt() != 0) {
                    *error = QStringLiteral("需求分析和评审必须使用只读会话。");
                    return false;
                }
            }
            QJsonObject flow{{"id", id},
                             {"requirement", parent["id"]},
                             {"revision", revision},
                             {"bindings", input["bindings"]},
                             {"minScore", input["minScore"]},
                             {"maxRounds", input["maxRounds"]},
                             {"state", int(FlowState::Draft)},
                             {"deliveryConsent", 0},
                             {"detail", ""},
                             {"planning", QJsonArray{}},
                             {"jobs", QJsonArray{}},
                             {"acceptance", QJsonArray{}},
                             {"createdAt", now()}};
            if (!addRequirementPlanning(root, flow, {}, error))
                return false;
            auto flows = root["requirementFlows"].toArray();
            flows.append(flow);
            root["requirementFlows"] = flows;
            root["version"] = qMax(4, root["version"].toInt());
            return true;
        }))
        return {};
    return id;
}
bool TeamRuntime::requirementFlowAction(const QString &id, int operation) {
    return commit([&](QJsonObject &root, QString *error) { return applyRequirementFlowAction(root,id,operation,error); });
}
bool TeamRuntime::applyRequirementFlowAction(QJsonObject &root,const QString &id,int operation,QString *error) {
        auto flow = find(root, "requirementFlows", id);
        if (flow.isEmpty() || operation < 1 || operation > 10) {
            *error = QStringLiteral("需求流程或操作无效。");
            return false;
        }
        const int before = flow["state"].toInt();
        if (before == int(FlowState::Cancelled) || before == int(FlowState::Complete)) {
            *error = QStringLiteral("已取消或完成的需求流程不能重新执行。");
            return false;
        }
        // 详情页和 CLI 与消息卡共用版本门槛。保留旧批次历史与恢复能力，不把旧审批用于新修订。
        if (operation == 2 || operation == 3 || operation == 4 || operation == 5) {
            const auto demand = find(root, "requirements", flow["requirement"].toString());
            if (demand.isEmpty() || flow["revision"].toInt() != demand["versions"].toArray().size()) {
                *error = QStringLiteral("需求版本已变化，请重新打开后编辑。");
                return false;
            }
            if ((operation == 2 && lastStage(root, flow, "review")["reviewDecision"] == 1) ||
                (operation == 4 && flow["deliveryConsent"] == 1)) {
                *error = QStringLiteral("当前需求流程状态不允许此操作。");
                return false;
            }
        }
        // 旧版只升级本需求的验收契约，不派发、不代替放行，也不重置轮次或未知回执。
        if (operation == 9) {
            if (flow.contains("acceptance") || before == int(FlowState::Active)) {
                *error = QStringLiteral("仅可升级未启用整体验收且未运行的需求流程。");
                return false;
            }
            const auto batch = orchestration::requirementFlowWorkflows(flow);
            for (const auto &value : root["tasks"].toArray()) {
                const auto task = value.toObject();
                if (batch.contains(task["workflow"]) &&
                    (task["state"] == 2 || task["state"] == 3 || task["state"] == 7)) {
                    *error = QStringLiteral("请先核对未结束的执行，或检查恢复次数。");
                    return false;
                }
            }
            flow["acceptance"] = QJsonArray{};
            return replace(root, "requirementFlows", flow);
        }
        flow.remove("pendingDispatch");
        if (operation == 1 && (before == int(FlowState::Draft) || before == int(FlowState::Paused))) {
            flow["state"] = int(FlowState::Active);
            replace(root, "requirementFlows", flow);
            // 与图启动共用锁内归属检查。失败回滚本次启动，不改变另一条流程。
            if (orchestration::conflictingWorkflows(root).contains(flow["planning"].toArray().last().toString())) {
                *error = QStringLiteral("同一需求修订的工作区已有绑定流程，请先核对原批次。");
                return false;
            }
            if (before == int(FlowState::Draft) &&
                !queuePlan(root, flow["planning"].toArray().last().toString(), error))
                return false;
        } else if (operation == 2 && before == int(FlowState::Active) && flow["jobs"].toArray().isEmpty()) {
            auto review = lastStage(root, flow, "review");
            const auto verdict = orchestration::requirementVerdict(review["result"].toString(), true, error);
            QString parseError;
            const auto jobs = orchestration::requirementBreakdown(
                lastStage(root, flow, "decomposition")["result"].toString(), &parseError);
            if (review["state"] != 4 || verdict["decision"] != 1 ||
                verdict["score"].toInt() < flow["minScore"].toInt() || jobs.isEmpty()) {
                if (error->isEmpty())
                    *error = parseError.isEmpty() ? QStringLiteral("评审未达到放行条件。") : parseError;
                return false;
            }
            if (review["reviewDecision"] == 2) {
                *error = QStringLiteral("此轮评审已被要求返工，不能覆盖为通过。");
                return false;
            }
            review["reviewDecision"] = 1;
            if (!replace(root, "tasks", review))
                return false;
        } else if (operation == 3 && flow["jobs"].toArray().isEmpty()) {
            const auto review = lastStage(root, flow, "review");
            const auto old = flow["planning"].toArray().last().toString();
            auto tasks = root["tasks"].toArray();
            for (qsizetype i = 0; i < tasks.size(); ++i) {
                auto t = tasks[i].toObject();
                if (t["workflow"] != old)
                    continue;
                if (t["state"] == 2 || t["state"] == 3 || t["state"] == 7) {
                    *error = QStringLiteral("仍有运行或结果待核对的阶段，不能重新分析。");
                    return false;
                }
                if (t["state"] == 0 || t["state"] == 1 || t["state"] == 8) {
                    t["state"] = 6;
                    t["updatedAt"] = now();
                    tasks[i] = t;
                }
            }
            root["tasks"] = tasks;
            flow["state"] = int(FlowState::Active);
            if (!addRequirementPlanning(
                    root, flow,
                    (review["reviewFeedback"].toString() + "\n" + review["result"].toString()).trimmed(),
                    error))
                return false;
            replace(root, "requirementFlows", flow);
            if (!queuePlan(root, flow["planning"].toArray().last().toString(), error))
                return false;
        } else if (operation == 4 && before == int(FlowState::Active) && !flow["jobs"].toArray().isEmpty())
            flow["deliveryConsent"] = 1;
        else if ((operation == 5 || operation == 10) && before == int(FlowState::Active) && !flow["jobs"].toArray().isEmpty()) {
            if (!accepted(root, flow) || !orchestration::acceptancePassed(root, flow)) {
                *error = QStringLiteral("任务交付或整体验收尚未通过，不能完成需求验收。");
                return false;
            }
            // 用户最终确认与人工参与回写走同一校验，禁止沿用已变化的文件快照。
            auto finalTask = orchestration::acceptanceTask(root, flow);
            if (finalTask["evidencePolicy"] == 1) {
                const auto binding = find(root, "bindings", finalTask["binding"].toString());
                LocalAssignmentContext ctx;
                if (!validateBinding(binding, &ctx, error) ||
                    !context(binding["assignment"].toString(), binding["grant"].toString(),
                             binding["workspace"].toString(), "artifact.read", &ctx, error)) return false;
                const auto cwd = m_host.chat.agent()->teamSessionSettings(binding["session"].toString())
                    .value("executionCwd").toString();
                const auto issue = orchestration::verifyDelivery(root, finalTask, cwd, false);
                if (!issue.isEmpty()) {
                    if (operation != 10) { *error = issue; return false; }
                    // 仅作废本次失效的整体验收，保留原回执、开发任务和业务轮次。重新派发须再次确认。
                    finalTask["state"] = int(TeamTaskState::Failed);
                    finalTask["updatedAt"] = now();
                    flow["state"] = int(FlowState::Blocked);
                    flow["detail"] = issue;
                    return replace(root, "tasks", finalTask) && replace(root, "requirementFlows", flow);
                }
            }
            if (operation == 10) {
                *error = QStringLiteral("验收证据仍然有效，无需重新派发。");
                return false;
            }
            flow["state"] = int(FlowState::Complete);
        } else if (operation == 6 && before == int(FlowState::Active))
            flow["state"] = int(FlowState::Paused);
        else if (operation == 7) {
            flow["state"] = int(FlowState::Cancelled);
            auto tasks = root["tasks"].toArray();
            const auto workflows = orchestration::requirementFlowWorkflows(flow);
            for (qsizetype i = 0; i < tasks.size(); ++i) {
                auto t = tasks[i].toObject();
                if (workflows.contains(t["workflow"]) &&
                    (t["state"] == 0 || t["state"] == 1 || t["state"] == 8)) {
                    t["state"] = 6;
                    t["updatedAt"] = now();
                    tasks[i] = t;
                }
            }
            root["tasks"] = tasks;
        } else if (operation == 8 && before == int(FlowState::Blocked)) {
            // 恢复不创建业务轮次，不绕过任职、人工放行、依赖或批次控制。
            const auto recovery=orchestration::recoveryStatus(root,flow);
            if (recovery["mode"]!=int(orchestration::Recovery::None)) {
                if (!orchestration::resumeSteps(root,flow,error))return false;
                for (auto v:recovery["steps"].toArray()) {
                    const auto task=find(root,"tasks",v.toString());
                    const auto binding=find(root,"bindings",task["binding"].toString());
                    LocalAssignmentContext ctx;
                    if (!validateBinding(binding,&ctx,error))return false;
                    if (task["executionSnapshot"]!=freezeExecution(ctx.execution) ||
                        m_host.chat.agent()->activeSession(executionSession(task, binding)) ||
                        orchestration::workflowControl(root,task["workflow"].toString())!=0) {
                        *error=QStringLiteral("任职已变化、会话仍在执行或批次不可调度，请核对后再恢复。");return false;
                    }
                }
                return true;
            }
            // 业务验收明确退回才创建新的验收轮次；已通过的开发任务保持不动。
            if (!flow.contains("acceptance") || !accepted(root,flow) ||
                orchestration::acceptancePassed(root,flow) || !addRequirementAcceptance(root,flow,error)) {
                if(error->isEmpty())*error=QStringLiteral("没有可恢复的执行，请核对原计划和返工上限。");
                return false;
            }
            flow["state"]=int(FlowState::Active);
            flow["detail"]="";
        } else {
            *error = QStringLiteral("当前需求流程状态不允许此操作。");
            return false;
        }
        return replace(root, "requirementFlows", flow);
}
void TeamRuntime::pumpRequirementFlows() {
    const auto conflicts = orchestration::conflictingWorkflows(m_data);
    for (const auto &v : m_data.value("requirementFlows").toArray()) {
        const auto observed = v.toObject();
        if (conflicts.contains(observed["planning"].toArray().last().toString())) continue;
        // 只对本轮挂起的精确派发自动收取迟到回执。取消、暂停、手工关闭和其他阻塞不自动唤醒。
        if(observed["state"]==int(FlowState::Blocked) && observed.contains("pendingDispatch")) {
            const auto dispatch=observed["pendingDispatch"];
            for(const auto &v:m_data["tasks"].toArray()){
                const auto t=v.toObject();
                if(t["dispatch"]!=dispatch || t["state"]!=4)continue;
                commit([&](QJsonObject &root,QString *){
                    auto flow=find(root,"requirementFlows",observed["id"].toString());
                    if(flow!=observed || find(root,"tasks",t["id"].toString())!=t)return true;
                    flow.remove("pendingDispatch");
                    flow["state"]=int(FlowState::Active);
                    flow["detail"]="";
                    return replace(root,"requirementFlows",flow);
                });
                return;
            }
        }
        if (observed["state"] != int(FlowState::Active))
            continue;
        const auto review = lastStage(m_data, observed, "review");
        const auto jobs = observed["jobs"].toArray();
        bool transition = false;
        if (jobs.isEmpty() && review["state"] == 4) {
            QString parseError;
            const auto verdict =
                orchestration::requirementVerdict(review["result"].toString(), true, &parseError);
            transition = verdict.isEmpty() || verdict["decision"] == 2 ||
                         verdict["score"].toInt() < observed["minScore"].toInt() ||
                         review["reviewDecision"] != 0;
        }
        const auto breakdownStep=lastStage(m_data,observed,"decomposition");
        if (jobs.isEmpty() && orchestration::classifyStep(breakdownStep)==orchestration::FlowFault::Protocol)
            transition=true;
        if (jobs.isEmpty() && !transition) {
            for (const auto &w : QJsonArray{observed["planning"].toArray().last()})
                for (const auto &t : m_data["tasks"].toArray())
                    if (t.toObject()["workflow"] == w &&
                        (t.toObject()["state"] == 5 || t.toObject()["state"] == 6 ||
                         t.toObject()["state"] == 7 || t.toObject()["state"] == 8))
                        transition = true;
        }
        for (const auto &j : jobs) {
            const auto job = j.toObject();
            const auto wf = job["attempts"].toArray().last().toString();
            const auto validation = stage(m_data, wf, "validation");
            if (validation["state"] == 4 && !passed(m_data, job))
                transition = true;
            if (observed["deliveryConsent"] == 1 && stage(m_data, wf, "development")["state"] == 0 &&
                orchestration::workflowControl(m_data, wf) == 0)
                transition = true;
            for (const auto &t : m_data["tasks"].toArray())
                if (t.toObject()["workflow"] == wf &&
                    (t.toObject()["state"] == 5 || t.toObject()["state"] == 6 || t.toObject()["state"] == 7 ||
                     t.toObject()["state"] == 8))
                    transition = true;
        }
        if (observed.contains("acceptance") && accepted(m_data, observed)) {
            const auto finalTask = orchestration::acceptanceTask(m_data, observed);
            const int state = finalTask["state"].toInt(-1);
            const bool inFlight = state == 1 || state == 2 || state == 3;
            transition |= finalTask.isEmpty() || (!inFlight && !orchestration::acceptanceCurrent(m_data, observed)) ||
                          state == 0 || state == 5 || state == 6 || state == 7 || state == 8 ||
                          (state == 4 && !orchestration::acceptancePassed(m_data, observed));
        }
        if (!transition)
            continue;
        commit([&](QJsonObject &root, QString *error) {
            auto flow = find(root, "requirementFlows", observed["id"].toString());
            if (flow != observed)
                return true;
            QString why;
            auto block = [&] {
                flow["state"] = int(FlowState::Blocked);
                flow["detail"] = why.left(1024);
                return replace(root, "requirementFlows", flow);
            };
            // 自动补证只复用原验证员工和已授权工作区，不自动新增执行能力。
            auto supplement = [&](const QJsonObject &task) {
                const auto binding = find(root, "bindings", task["binding"].toString());
                LocalAssignmentContext ctx, allowed;
                if (flow["deliveryConsent"] != 1 || task["binding"] != flow["bindings"].toArray().at(3) ||
                    orchestration::workflowControl(root, task["workflow"].toString()) != 0 ||
                    !validateBinding(binding, &ctx, &why) || task["executionSnapshot"] != freezeExecution(ctx.execution) ||
                    m_host.chat.agent()->activeSession(executionSession(task, binding)) ||
                    !context(binding["assignment"].toString(), binding["grant"].toString(),
                             task["workspace"].toString(), "artifact.read", &allowed, &why)) {
                    if (why.isEmpty()) why = QStringLiteral("请核对原验证员工、授权和批次状态后再补证。");
                    return false;
                }
                return orchestration::supplementEvidence(root, task, &why);
            };
            const auto currentReview = lastStage(root, flow, "review");
            // 异常和结果未知只保留证据，不以自动重试名义重放外部动作。
            QJsonArray currentWorkflows{flow["planning"].toArray().last()};
            for (const auto &j : flow["jobs"].toArray())
                currentWorkflows.append(j.toObject()["attempts"].toArray().last());
            const auto acceptance = flow.value("acceptance").toArray();
            if (!acceptance.isEmpty()) currentWorkflows.append(acceptance.last().toObject()["workflow"]);
            for (const auto &w : currentWorkflows)
                for (const auto &t : root["tasks"].toArray()) {
                    const auto step = t.toObject();
                    if (step["workflow"] == w && (step["state"] == 5 || step["state"] == 6 ||
                                                  step["state"] == 7 || step["state"] == 8)) {
                        if(step["state"]==7)flow["pendingDispatch"]=step["dispatch"];
                        // 对已明确的文件核对失败给出具体缺口，避免引导用户重新开发。
                        if (step["state"] == 5 && step["evidencePolicy"] == 1 &&
                            step["result"].toString().section('\n', 0, 0) == orchestration::fileEvidenceIssue) {
                            why = orchestration::fileEvidenceIssue;
                            return block();
                        }
                        why = step["title"].toString() + (step["state"]==7
                            ? QStringLiteral(" · 结果待核对，收到同一派发的成功回执后自动继续。")
                            : QStringLiteral(" · 执行未完成，已保留前置成果。"));
                        return block();
                    }
                }
            if (flow["jobs"].toArray().isEmpty()) {
                if (orchestration::classifyStep(lastStage(root,flow,"decomposition"))==orchestration::FlowFault::Protocol) {
                    why=QStringLiteral("任务分解格式无效，请恢复后重新评审。");
                    return block();
                }
                const auto verdict =
                    orchestration::requirementVerdict(currentReview["result"].toString(), true, &why);
                if (verdict.isEmpty())
                    return block();
                if (verdict["decision"] == 2 || verdict["score"].toInt() < flow["minScore"].toInt() ||
                    currentReview["reviewDecision"] == 2) {
                    if (!addRequirementPlanning(root, flow,
                                                (currentReview["reviewFeedback"].toString() + "\n" +
                                                 verdict["summary"].toString())
                                                    .trimmed(),
                                                &why))
                        return block();
                    replace(root, "requirementFlows", flow);
                    if (!queuePlan(root, flow["planning"].toArray().last().toString(), error))
                        return false;
                } else if (currentReview["reviewDecision"] == 1) {
                    const auto breakdown = orchestration::requirementBreakdown(
                        lastStage(root, flow, "decomposition")["result"].toString(), &why);
                    if (breakdown.isEmpty())
                        return block();
                    if (!addRequirementDelivery(root, flow, breakdown, &why))
                        return block();
                } else
                    return true;
            } else {
                for (const auto &j : flow["jobs"].toArray()) {
                    const auto job = j.toObject();
                    const auto wf = job["attempts"].toArray().last().toString();
                    const auto validation = stage(root, wf, "validation");
                    if (validation["state"] == 4 && !passed(root, job)) {
                        const auto verdict =
                            orchestration::requirementVerdict(validation["result"].toString(), false, &why);
                        if (verdict.isEmpty())
                            return block();
                        if (verdict["decision"] == int(orchestration::VerificationDecision::Missing)) {
                            if (!supplement(validation)) return block();
                            continue;
                        }
                        if (verdict["decision"] != 2 || !addRequirementDelivery(root, flow, QJsonArray{job}, &why))
                            return block();
                    }
                }
                replace(root, "requirementFlows", flow);
                if (flow["deliveryConsent"] == 1)
                    for (const auto &j : flow["jobs"].toArray()) {
                        const auto wf = j.toObject()["attempts"].toArray().last().toString();
                        if (stage(root, wf, "development")["state"] == 0 &&
                            orchestration::workflowControl(root, wf) == 0 && !queuePlan(root, wf, error))
                            return false;
                    }
            }
            if (flow.contains("acceptance") && accepted(root, flow)) {
                auto finalTask = orchestration::acceptanceTask(root, flow);
                if (!orchestration::acceptanceCurrent(root, flow)) {
                    // 在途验收先结束再判断，不能对同一交付同时派发两轮。
                    if (!finalTask.isEmpty() && (finalTask["state"] == 1 || finalTask["state"] == 2 || finalTask["state"] == 3))
                        return true;
                    if (!addRequirementAcceptance(root, flow, &why)) return block();
                    replace(root, "requirementFlows", flow);
                    finalTask = orchestration::acceptanceTask(root, flow);
                }
                if (finalTask["state"] == 0 && !queuePlan(root, finalTask["workflow"].toString(), error)) return false;
                if (finalTask["state"] == 4 && !orchestration::acceptancePassed(root, flow)) {
                    const auto verdict = orchestration::requirementVerdict(finalTask["result"].toString(), false, &why);
                    if (verdict["decision"] == int(orchestration::VerificationDecision::Missing)) {
                        if (!supplement(finalTask)) return block();
                        return replace(root, "requirementFlows", flow);
                    }
                    // 只允许精准命中当前来源的开发任务，旧轮次、跨需求或存在下游影响的计划须人工确认。
                    const auto target = verdict["replan"].toObject()["target"].toString();
                    const auto jobs = flow["jobs"].toArray();
                    if (verdict["decision"] == 2 && !target.isEmpty() && flow["deliveryConsent"] == 1 &&
                        flow["acceptance"].toArray().size() < flow["maxRounds"].toInt() &&
                        orchestration::workflowControl(root, finalTask["workflow"].toString()) == 0) {
                        for (auto item : jobs) {
                            auto job = item.toObject();
                            const auto wf = job["attempts"].toArray().last().toString();
                            if (stage(root, wf, "development")["id"] != target ||
                                orchestration::workflowControl(root, wf) != 0) continue;
                            for (const auto &other : jobs)
                                if (other.toObject()["dependencies"].toArray().contains(job["key"])) {
                                    why = QStringLiteral("调整涉及下游任务，请先确认影响范围。");
                                    return block();
                                }
                            job["acceptanceCorrection"] = verdict;
                            if (!addRequirementDelivery(root, flow, QJsonArray{job}, &why)) return block();
                            return replace(root, "requirementFlows", flow);
                        }
                    }
                    why = QStringLiteral("整体验收未通过，请查看验收报告并将意见关联到原任务。");
                    return block();
                }
            }
            return replace(root, "requirementFlows", flow);
        });
        return;
    }
}
// 关联区按执行 ID 区分每轮审核和验证。只投影结论与评分，不把模型原文拼进副标题。
QVariantMap TeamRuntime::requirementConversationDetails(const QString &flowId) const {
    const auto flow = find(m_data, "requirementFlows", flowId);
    if (flow.isEmpty())
        return {};
    auto details = requirementFlowDetails(flowId);
    QHash<QString, QString> keys;
    for (const auto &round : flow["planning"].toArray())
        keys.insert(round.toString(), "review");
    for (const auto &job : flow["jobs"].toArray())
        keys.insert(job.toObject()["attempts"].toArray().last().toString(), "validation");
    for (const auto &round : flow["acceptance"].toArray())
        keys.insert(round.toObject()["workflow"].toString(), "acceptance");

    QVariantMap verdicts;
    for (const auto &value : m_data["tasks"].toArray()) {
        const auto task = value.toObject();
        const auto key = keys.value(task["workflow"].toString());
        if (key.isEmpty() || task["plan"].toObject()["key"] != key ||
            task["state"] != int(TeamTaskState::Complete))
            continue;
        QString error;
        auto verdict = orchestration::requirementVerdict(task["result"].toString(), key == "review", &error);
        verdict.remove("summary");
        verdicts.insert(task["id"].toString(), verdict.toVariantMap());
    }
    // 返工更换了来源后，历史轮次仍可追溯，但不能再作为当前版本交付。
    details["sourcesCurrent"] = orchestration::acceptanceCurrent(m_data, flow);
    details["stepVerdicts"] = verdicts;
    return details;
}

// 计划放行前只展示当前轮已授权的拆解标题，不提前生成任务、会话或派发记录。
QStringList TeamRuntime::requirementPlanTitles(const QString &flowId) {
    const auto flow = find(m_data, "requirementFlows", flowId);
    if (flow.isEmpty() || !flow["jobs"].toArray().isEmpty())
        return {};
    const auto task = lastStage(m_data, flow, "decomposition");
    const auto binding = find(m_data, "bindings", task["binding"].toString());
    const auto requirement = find(m_data, "requirements", flow["requirement"].toString());
    if (task["state"] != int(TeamTaskState::Complete) || binding.isEmpty() || requirement.isEmpty() ||
        binding["project"] != task["project"] || requirement["project"] != task["project"])
        return {};
    LocalAssignmentContext access;
    QString error;
    if (!context(binding["assignment"].toString(), binding["grant"].toString(),
                 task["workspace"].toString(), "artifact.read", &access, &error) ||
        access.projectId != task["project"].toString())
        return {};

    // 与正式放行复用相同的结构校验，拒绝从未通过校验的文本提取伪任务。
    QStringList titles;
    for (const auto &entry : orchestration::requirementBreakdown(task["result"].toString(), &error))
        titles.append(entry.toObject()["title"].toString().simplified());
    return titles;
}

QVariantMap TeamRuntime::requirementFlowDetails(const QString &id) const {
    const auto flow = find(m_data, "requirementFlows", id);
    if (flow.isEmpty())
        return {};
    auto out = flow;
    QJsonArray stages;
    for (const auto &key : {"analysis", "decomposition", "review"})
        stages.append(lastStage(m_data, flow, key));
    const auto finalTask = orchestration::acceptanceTask(m_data, flow);
    if (!finalTask.isEmpty()) stages.append(finalTask);
    out["stages"] = stages;
    out["acceptanceReady"] = accepted(m_data, flow) && orchestration::acceptancePassed(m_data, flow);
    QString error;
    const auto verdict = orchestration::requirementVerdict(
        lastStage(m_data, flow, "review")["result"].toString(), true, &error);
    out["verdict"] = verdict;
    int complete = 0;
    bool verifying = false;
    for (const auto &j : flow["jobs"].toArray()) {
        const auto job = j.toObject();
        if (passed(m_data, job))
            ++complete;
        const auto wf = job["attempts"].toArray().last().toString();
        if (stage(m_data, wf, "development")["state"] == 4 && !passed(m_data, job))
            verifying = true;
    }
    auto phase = Phase::Draft;
    if (flow["state"] == int(FlowState::Complete))
        phase = Phase::Complete;
    else if (flow["state"] == int(FlowState::Blocked))
        phase = Phase::Blocked;
    else if (flow["state"] == int(FlowState::Paused))
        phase = Phase::Paused;
    else if (flow["state"] == int(FlowState::Cancelled))
        phase = Phase::Cancelled;
    else if (flow["state"] == int(FlowState::Active)) {
        if (flow["jobs"].toArray().isEmpty())
            phase = stages[0].toObject()["state"] != 4   ? Phase::Analysis
                    : stages[1].toObject()["state"] != 4 ? Phase::Decomposition
                                                         : Phase::Review;
        else
            phase = accepted(m_data, flow) ? Phase::Acceptance
                    : verifying            ? Phase::Verification
                                           : Phase::Development;
    }
    out["recovery"] = orchestration::recoveryStatus(m_data,flow);
    out["canUpgrade"] = !flow.contains("acceptance") &&
        (flow["state"] == int(FlowState::Draft) || flow["state"] == int(FlowState::Paused)
         || flow["state"] == int(FlowState::Blocked));
    out["repeatAcceptance"] = flow["state"]==int(FlowState::Blocked) && flow.contains("acceptance") &&
        flow["acceptance"].toArray().size()<flow["maxRounds"].toInt() && accepted(m_data,flow)
        && !orchestration::acceptancePassed(m_data,flow);
    out["phase"] = int(phase);
    out["executionOverview"] = orchestration::executionOverview(m_data, orchestration::ExecutionOwner::Requirement, out, m_pendingToolApprovals);
    out["complete"] = complete;
    return out.toVariantMap();
}
} // namespace exagent::teams
