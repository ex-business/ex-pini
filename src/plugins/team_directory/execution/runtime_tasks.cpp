#include "runtime/workflow/manager_capacity.h"
#include "plugins/team_directory/skills/skill_catalog.h"
#include "domain/ipc/protocol.h"
#include "runtime/workflow/plan_contract.h"
#include "runtime/workflow/graph_execution.h"
#include "plugins/network_workers/protocol.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/employees/employee_configuration_store.h"
#include "plugins/team_directory/team_runtime.h"
#include "plugins/team_directory/orchestration/workflow_control.h"
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QScopeGuard>
#include <QStandardPaths>
#include <QUuid>
namespace exagent::teams {
using namespace runtime_detail;
QJsonObject TeamRuntime::taskRecord(const QJsonObject &p, const QJsonObject &data, QString *error, bool graphNode, const QJsonObject &snapshot) {
    const QSet<QString> fields{"binding", "title", "prompt",         "dependencies",
                               "run",     "kind",  "timeoutSeconds", "purpose"};
    for (auto it = p.begin(); it != p.end(); ++it)
        if (!fields.contains(it.key())) {
            *error = QStringLiteral("任务包含未知字段。");
            return {};
        }
    LocalAssignmentContext ctx;
    const auto binding = find(data, "bindings", p["binding"].toString());
    if (!text(p["title"], 120) || !text(p["prompt"], 8192) || !validateBinding(binding, &ctx, error, snapshot)) {
        if (error->isEmpty())
            *error = QStringLiteral("请填写任务标题、正文与有效任职绑定。");
        return {};
    }
    // 扩容只适用于引擎派发的已确认经理批次，手工提交不能借用批次号扩大额度。
    const int limit=graphNode ? orchestration::taskCapacity(find(data,"graphRuns",p["run"].toString())) : 64;
    const auto dependencies = p["dependencies"].isUndefined() ? QJsonArray{} : p["dependencies"].toArray();
    if ((!p["dependencies"].isUndefined() && !p["dependencies"].isArray()) || dependencies.size() > limit) {
        *error = QStringLiteral("任务依赖格式无效。");
        return {};
    }
    QSet<QString> seen;
    const auto kindValue = p["kind"].isUndefined() ? QJsonValue(1) : p["kind"];
    if (!ipc::integer(kindValue, 1, 3)) {
        *error = QStringLiteral("任务类型须为工作1、审查2或集成3。");
        return {};
    }
    const int kind = kindValue.toInt();
    const auto timeout = p["timeoutSeconds"].isUndefined() ? QJsonValue(900) : p["timeoutSeconds"];
    if (!ipc::integer(timeout, 30, 86400)) {
        *error = QStringLiteral("执行时限须为30到86400秒。");
        return {};
    }
    if (kind > 1) {
        LocalAssignmentContext allowed;
        if (!context(binding["assignment"].toString(), binding["grant"].toString(), ctx.workspaceId,
                     kind == 2 ? "review.create" : "git.merge", &allowed, error)) {
            return {};
        }
    }
    bool reviewDependency = false;
    for (const auto &dep : dependencies) {
        const auto prior = find(data, "tasks", dep.toString());
        if (prior.isEmpty() || prior["project"] != ctx.projectId || prior["team"] != ctx.execution.teamId ||
            seen.contains(dep.toString())) {
            *error = QStringLiteral("依赖任务必须是同团队同项目中已存在的任务，不能重复。");
            return {};
        }
        seen.insert(dep.toString());
        if (kind == 2 && prior["assignment"] == ctx.assignment.id) {
            *error = QStringLiteral("审查必须由独立任职承担，不能自审。");
            return {};
        }
        if (prior["kind"] == 2)
            reviewDependency = true;
    }
    if ((kind == 2 && dependencies.isEmpty()) || (kind == 3 && !reviewDependency)) {
        *error = QStringLiteral("审查需要前置工作，集成需要前置审查。");
        return {};
    }
    QString workflow = p["run"].toString();
    if (workflow.isEmpty())
        workflow = dependencies.isEmpty()
                       ? uuid()
                       : find(data, "tasks", dependencies.first().toString())["workflow"].toString();
    if (QUuid(workflow).isNull()) {
        *error = QStringLiteral("团队执行批次标识无效。");
        return {};
    }
    for (const auto &dep : dependencies)
        if (find(data, "tasks", dep.toString())["workflow"] != workflow) {
            *error = QStringLiteral("前置任务须属于同一执行批次。");
            return {};
        }
    for (const auto &v : data["tasks"].toArray()) {
        const auto prior = v.toObject();
        if (prior["workflow"] == workflow &&
            (prior["project"] != ctx.projectId || prior["team"] != ctx.execution.teamId)) {
            *error = QStringLiteral("执行批次不能跨团队或项目复用。");
            return {};
        }
    }
    int workflowTasks = 0;
    for (const auto &v : data["tasks"].toArray())
        if (v.toObject()["workflow"] == workflow)
            ++workflowTasks;
    if (workflowTasks >= limit) {
        *error = QStringLiteral("单个执行批次最多%1项任务，请拆分目标。").arg(limit);
        return {};
    }
    if (p.contains("purpose") &&
        (!ipc::integer(p["purpose"], int(orchestration::TaskPurpose::Work),
                       int(orchestration::TaskPurpose::Planning)) ||
         (p["purpose"] == int(orchestration::TaskPurpose::Planning) &&
          (kind != 1 ||
           m_host.chat.agent()->teamSessionSettings(binding["session"].toString()).value("write").toInt() !=
               0)))) {
        *error = QStringLiteral("规划任务用途须为1且使用只读工作任务。");
        return {};
    }
    const auto id = uuid();
    QJsonObject task{{"id", id},
                     {"workflow", workflow},
                     {"dispatch", uuid()},
                     {"binding", binding["id"]},
                     {"assignment", ctx.assignment.id},
                     {"team", ctx.execution.teamId},
                     {"project", ctx.projectId},
                     {"workspace", ctx.workspaceId},
                     {"title", p["title"]},
                     {"prompt", p["prompt"]},
                     {"dependencies", dependencies},
                     {"kind", kind},
                     {"reviewDecision", 0},
                     {"timeoutSeconds", timeout},
                     {"startedAt", ""},
                     {"state", 0},
                     {"configurationRevision", ctx.execution.profileRevision},
                     {"executionSnapshot", snapshot.contains("batch") ? snapshot : freezeExecution(ctx.execution)},
                     {"createdAt", now()},
                     {"updatedAt", now()},
                     {"run", ""},
                     {"result", ""}};
    // 普通任务在创建时固定范围；流程任务使用启动时的节点快照。
    if(!graphNode){
        const auto catalog=skills::load(error);
        if(!error->isEmpty())return {};
        const auto pins=skills::applicable(catalog,ctx.execution.teamId,ctx.projectId,{},error);
        if(!error->isEmpty())return {};
        if(!pins.isEmpty())task["scopeSkills"]=pins;
    }
    if (p.contains("purpose"))
        task["purpose"] = p["purpose"];
    auto employee=EmployeeConfigurationStore(rootPath()+"/employee-configurations").read(ctx.execution.memberId,error);
    if(employee.isEmpty())return {};
    // 空技能列表也必须固定，不能在返工时引入新分配。记忆单独按当前可见范围过滤。
    if (snapshot.contains("batch"))
        employee["skills"] = snapshot["batch"].toObject()["personal"];
    if(employee["revision"].toInt()>0 || !employee["skills"].toArray().isEmpty())
        task["employeeConfiguration"]=EmployeeConfigurationStore::visible(employee,ctx.memoryAccess());
    return task;
}

QString TeamRuntime::createTask(const QVariantMap &request) {
    QString id;
    if (!commit([&](QJsonObject &root, QString *error) {
            // 已保存计划的步骤集合固定，不能经单项入口暗中追加未预览工作。
            const auto workflow = request.value("run").toString();
            if (!workflow.isEmpty() && !find(root,"graphRuns",workflow).isEmpty()) {
                *error=QStringLiteral("此批次由流程图管理，不能从单项入口追加任务。");return false;
            }
            if (!workflow.isEmpty())
                for (const auto &v : root["tasks"].toArray()) {
                    const auto prior = v.toObject();
                    if (prior["workflow"] == workflow && prior.contains("plan")) {
                        *error = QStringLiteral("计划批次不能追加单项任务，请创建新计划重新确认。");
                        return false;
                    }
                }
            // 单项与整批计划共用同一校验，在账本锁内确定依赖、权限和执行快照。
            const auto task = taskRecord(QJsonObject::fromVariantMap(request), root, error);
            if (task.isEmpty())
                return false;
            if (orchestration::workflowControl(root,task["workflow"].toString())!=0) {
                *error=QStringLiteral("批次已暂停或取消，不能追加新任务。");return false;
            }
            auto tasks = root["tasks"].toArray();
            tasks.append(task);
            root["tasks"] = tasks;
            id = task["id"].toString();
            return true;
        }))
        return {};
    return id;
}

bool TeamRuntime::saveTask(QJsonObject row, int expectedState) {
    row["updatedAt"] = now();
    return commit([&](QJsonObject &root, QString *error) {
        const auto current = find(root, "tasks", row["id"].toString());
        if (current["state"].toInt(-1) != expectedState || current["dispatch"] != row["dispatch"]) {
            *error = QStringLiteral("任务状态已变化，请重新读取。");
            return false;
        }
        // 获取任职租约后仍在账本锁内重验控制，暂停/取消不能与排队到派发的切换穿插。
        if ((row["state"]==1 || row["state"]==2) &&
            orchestration::workflowControl(root,row["workflow"].toString())!=0) {
            *error=QStringLiteral("批次已暂停或取消，未开始新的派发。");return false;
        }
        return replace(root, "tasks", row);
    });
}

bool TeamRuntime::action(const QString &id, int operation) {
    if (!writable()) {
        m_error = QStringLiteral("只读宿主不能操作执行任务。");
        emit changed();
        return false;
    }
    reload();
    auto task = find(m_data, "tasks", id);
    const int before = task["state"].toInt(-1);
    if (task.isEmpty() || operation < 1 || operation > 7) {
        m_error = QStringLiteral("任务或操作无效。");
        emit changed();
        return false;
    }
    if (operation == 1 && before == 0) {
        task["state"] = 1;
        return saveTask(task, before);
    }
    // 审查产出不等同批准；用户决定通过/返工，集成任务读取这一独立决策门。
    if ((operation == 6 || operation == 7) && before == 4 && task["kind"] == 2 &&
        task["reviewDecision"] == 0) {
        task["reviewDecision"] = operation == 6 ? 1 : 2;
        return saveTask(task, before);
    }
    if (operation == 2 && (before == 0 || before == 1 || before == 8)) {
        task["state"] = 6;
        return saveTask(task, before);
    }
    if (operation == 2 && (before == 2 || before == 3 || before == 7)) {
        const auto binding = find(m_data, "bindings", task["binding"].toString());
        const auto run = task["run"].toString();
        if (run.isEmpty()) {
            m_error = QStringLiteral("结果未知，先核对执行会话，不能直接释放任职。");
            emit changed();
            return false;
        }
        QString error;
        const auto reply =
            m_host.chat.agent()->remoteAgentAccess(executionSession(task, binding), 1, {{"run", run}}, &error);
        Q_UNUSED(reply);
        m_error = error;
        emit changed();
        return error.isEmpty();
    }
    // 不确定任务只有人工确认结束后可关闭；不会以“重试”名义重放已执行输入。
    if (operation == 3 && before == 7) {
        const auto binding = find(m_data, "bindings", task["binding"].toString());
        if (m_host.chat.agent()->activeSession(executionSession(task, binding))) {
            m_error = QStringLiteral("执行会话仍在运行，不能关闭待核对任务。");
            emit changed();
            return false;
        }
        if (!commit([&](QJsonObject &root, QString *error) {
            const auto current = find(root, "tasks", id);
            const auto graph = find(root, "graphRuns", task["workflow"].toString());
            // 旧客户端的单任务关闭不能覆盖图流程的迟到回执或正在进行的成果汇总。
            if (current != task || graph["state"] == int(orchestration::GraphRunState::Uncertain) ||
                graph["state"] == int(orchestration::GraphRunState::Running) ||
                graph["state"] == int(orchestration::GraphRunState::Paused)) {
                *error = QStringLiteral("执行状态已变化，请重新核对。");
                return false;
            }
            task["state"] = int(TeamTaskState::Failed);
            task["result"] = (closedDispatchPrefix() + task["result"].toString()).left(65536);
            task["updatedAt"] = now();
            return replace(root, "tasks", task);
        }))
            return false;
        auto lease = m_leases.find(task["dispatch"].toString());
        if (lease != m_leases.end()) {
            QString error;
            m_arbiter.release(*lease, &error);
            m_leases.erase(lease);
        }
        return true;
    }
    if ((operation == 4 || operation == 5) && before == 3) {
        const auto binding = find(m_data, "bindings", task["binding"].toString());
        QString error;
        if (operation == 4) {
            LocalAssignmentContext ctx;
            if (!validateBinding(binding, &ctx, &m_error, task["executionSnapshot"].toObject())) {
                emit changed();
                return false;
            }
        }
        const auto info =
            m_host.chat.agent()->remoteAgentAccess(executionSession(task, binding), 0, {}, &error);
        const auto approvals = info["approvals"].toArray();
        if (!error.isEmpty() || approvals.isEmpty()) {
            m_error = error.isEmpty() ? QStringLiteral("当前没有可处理的执行审批。") : error;
            emit changed();
            return false;
        }
        m_host.chat.agent()->remoteAgentAccess(executionSession(task, binding), 2,
                                               {{"run", task["run"]},
                                                {"token", approvals.first().toObject()["token"]},
                                                {"allow", operation == 4 ? 1 : 0}},
                                               &error);
        m_error = error;
        emit changed();
        return error.isEmpty();
    }
    m_error = QStringLiteral("此任务状态不允许该操作。");
    emit changed();
    return false;
}
} // namespace exagent::teams
