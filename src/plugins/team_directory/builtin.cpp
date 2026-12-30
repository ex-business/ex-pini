#include "domain/ipc/protocol.h"
#include "plugins/workbench_control/control_host.h"
#include "team_directory.h"
#include "team_runtime.h"
#include <QJsonArray>
#include <QPointer>
namespace exagent::builtin {
void registerConversationCommands(control::Host &host, teams::TeamRuntime *runtime);
void install_team_directory(control::Host &host) {
    auto *directory = new teams::TeamDirectory(&host);
    directory->setProjects(host.chat.projects());
    auto *runtime = new teams::TeamRuntime(host);
    host.chat.setTeamRuntime(runtime);
    // 与桌面独立窗口复用同一鉴权入口，插件销毁后旧员工会话不能退回普通会话。
    host.chat.transfer()->setThreadCheck([guard = QPointer<teams::TeamRuntime>(runtime)](const QString &id) {
        return guard && guard->employeeThreadAccess(id, {}).value("readable").toBool();
    });
    registerConversationCommands(host, runtime);
    // 桌面与 CLI 复用同一图执行接口，禁止另开绕过授权的后台派发路径。
    host.add("teams.graph-status", {}, [runtime](const QJsonObject &,QString *){return QJsonObject{{"error",runtime->error()},{"lastError",runtime->property("graphLastError").toString()},{"writable",runtime->writable()?1:0}};});
    host.add("teams.graph-get", {"project"}, [runtime](const QJsonObject &p,QString *error){const auto result=runtime->workflowGraph(p["project"].toString());if(result.contains("error"))*error=result.value("error").toString();return QJsonObject::fromVariantMap(result);});
    host.addTyped("teams.graph-skills", "只读技能预检。已发布流程传 version，可选 node、已绑定的 templateId。草稿传 graph、sourceVersion、choices。发布前用空 goal 预览，将 review 放入 record.skillReview。",
                  {{"project","string"},{"request","object"}}, [runtime](const QJsonObject &p, QString *error){
        const auto result = runtime->workflowSkillReview(p["project"].toString(), p["request"].toObject().toVariantMap());
        *error = result.value("error").toString();
        return QJsonObject::fromVariantMap(result);
    });
    host.add("teams.graph-save", {"project","record","revision"}, [runtime](const QJsonObject &p,QString *error){if(!ipc::integer(p["revision"],0,999999999)||!p["record"].isObject()||!runtime->saveWorkflowGraph(p["project"].toString(),p["record"].toObject().toVariantMap(),p["revision"].toInt()))*error=runtime->error().isEmpty()?QStringLiteral("图保存参数无效。"):runtime->error();return QJsonObject{{"ok",error->isEmpty()}};});
    host.add("teams.graph-validate", {"graph"}, [runtime](const QJsonObject &p,QString *){return QJsonObject{{"errors",QJsonArray::fromStringList(runtime->validateWorkflowGraph(p["graph"].toObject().toVariantMap()))}};});
    host.add("teams.graph-supplement", {"project","version","goal","run","task","focused"}, [runtime](const QJsonObject &p,QString *error){
        if((p.contains("focused") && !p["focused"].isBool()) || !ipc::integer(p["version"],1,30)){*error=QStringLiteral("运行参数无效。");return QJsonObject{};}
        const auto id=runtime->startEvidenceGraph(p["project"].toString(),p["version"].toInt(),p["goal"].toString(),p["run"].toString(),p["task"].toString(),p["focused"].toBool());
        if(id.isEmpty())*error=runtime->error();
        return QJsonObject{{"id",id}};
    });
    host.add("teams.graph-start", {"project","version","goal"}, [runtime](const QJsonObject &p,QString *error){
        const auto project=p["project"].toString();
        const auto version=p["version"].toInt();
        QString id;
        if (ipc::integer(p["version"],1,30)) {
            id=runtime->startWorkflowGraph(project,version,p["goal"].toString());
        }
        if (id.isEmpty()) *error=runtime->error().isEmpty()?QStringLiteral("运行参数无效。"):runtime->error();
        return QJsonObject{{"id",id}};
    });
    host.addTyped("teams.experience", "项目经验。operation 0 预览、1 按预览摘要授权、2 撤销。传 source 批次、review 退回或通过的独立审核任务、target 绑定、topic 适用范围，授权需 digest、expiresAt，撤销传 id。",
                  {{"request","object"}}, [runtime](const QJsonObject &p,QString *error){
        runtime->reload();
        return runtime->experienceCommand(p["request"].toObject(),error);
    });
    host.add("teams.graph-run", {"id"}, [runtime](const QJsonObject &p,QString *error){runtime->reload();const auto result=runtime->workflowGraphRunDetails(p["id"].toString());if(result.contains("error"))*error=result.value("error").toString();return QJsonObject::fromVariantMap(result);});
    host.add("teams.graph-runs", {"project"}, [runtime](const QJsonObject &p,QString *error){runtime->reload();if(!runtime->error().isEmpty())*error=runtime->error();return QJsonObject{{"items",QJsonArray::fromVariantList(runtime->workflowGraphRuns(p["project"].toString()))}};});
    host.addTyped("teams.graph-handoff", "仅当前宿主与指定暂停批次，确认允许或停止在指定工作区保存超长交接副本，其他可读会话也能看到副本。1 开启，0 停止，保留既有文件。",
                  {{"id","string"},{"project","string"},{"workspace","string"},{"mode","integer"},{"confirm","boolean"}},
                  [runtime](const QJsonObject &p, QString *error) {
        if (p["confirm"] != true || !ipc::integer(p["mode"],0,1))
            *error = QStringLiteral("需明确确认工作区交接副本范围。");
        else
            runtime->configureHandoff(p["id"].toString(), p["project"].toString(),
                                      p["workspace"].toString(), p["mode"] == 1, error);
        return QJsonObject{{"ok",error->isEmpty()}};
    });
    host.addTyped("teams.graph-reconcile", "按原批次和任务重新核对旧版误报遗漏的补验回执，仅可转为等待新增证据。",
                  {{"id","string"},{"task","string"}}, [runtime](const QJsonObject &p, QString *error) {
        if (!runtime->recheckDelivery(p["id"].toString(),p["task"].toString(),{},true))
            *error = runtime->error().isEmpty() ? QStringLiteral("无法补验当前交付。") : runtime->error();
        return QJsonObject{{"ok",error->isEmpty()}};
    });
    host.addTyped("teams.graph-recheck", "为原批次提交新增验证证据，仅重验当前报告，不批准交付。",
                  {{"id","string"},{"task","string"},{"path","string"}}, [runtime](const QJsonObject &p, QString *error) {
        if (!runtime->recheckDelivery(p["id"].toString(),p["task"].toString(),p["path"].toString()))
            *error = runtime->error().isEmpty() ? QStringLiteral("无法补验当前交付。") : runtime->error();
        return QJsonObject{{"ok",error->isEmpty()}};
    });
    host.addTyped("teams.graph-recovery", "读取待核对派发及确认凭据。mode 0 不可继续，1 可重试，2 可沿用成功回执，4 需确认新方案。",
                  {{"id","string"}}, [runtime](const QJsonObject &p, QString *error) {
        const auto result = runtime->graphRecovery(p["id"].toString());
        *error = result.value("error").toString();
        return QJsonObject::fromVariantMap(result);
    });
    host.addTyped("teams.graph-recover", "核对原执行后确认。1 仅重试当前任务，2 沿用已核实结果，3 终止本批，4 确认新方案后重新整改。",
                  {{"id","string"},{"decision","integer"},{"stamp","string"},{"confirm","boolean"}},
                  [runtime](const QJsonObject &p, QString *error) {
        if (p["confirm"] != true || !ipc::integer(p["decision"],1,4))
            *error = QStringLiteral("请先确认核对决定。");
        else if (!runtime->resolveGraphRecovery(p["id"].toString(),p["decision"].toInt(),p["stamp"].toString()))
            *error = runtime->error().isEmpty() ? QStringLiteral("执行状态已变化，请重新核对。") : runtime->error();
        return QJsonObject{{"ok",error->isEmpty()}};
    });
    host.add("teams.graph-action", {"id","operation","token"}, [runtime](const QJsonObject &p,QString *error){if(!ipc::integer(p["operation"],1,8)||!runtime->workflowGraphAction(p["id"].toString(),p["operation"].toInt(),p["token"].toString()))*error=runtime->error().isEmpty()?QStringLiteral("图运行操作无效。"):runtime->error();return QJsonObject{{"ok",error->isEmpty()}};});
    host.add("teams.graph-task", {"id","task"}, [runtime](const QJsonObject &p,QString *error){const auto result=runtime->workflowGraphTaskDetails(p["id"].toString(),p["task"].toString());if(result.contains("error"))*error=result.value("error").toString();return QJsonObject::fromVariantMap(result);});
    host.add("teams.graph-participation-contexts", {"id","token"}, [runtime](const QJsonObject &p,QString *){
        runtime->reload();return QJsonObject{{"items",QJsonArray::fromVariantList(runtime->graphParticipationContexts(p["id"].toString(),p["token"].toString()))}};
    });
    host.add("teams.graph-participation-open", {"id","token","binding"}, [runtime](const QJsonObject &p,QString *error){
        const auto result=runtime->openGraphParticipation(p["id"].toString(),p["token"].toString(),p["binding"].toString());
        if(result.contains("error"))*error=result["error"].toString();return QJsonObject::fromVariantMap(result);
    });
    host.add("teams.information-request", {"record"}, [runtime](const QJsonObject &p,QString *error){
        const auto id=runtime->createInformationRequest(p["record"].toObject().toVariantMap());
        if(id.isEmpty())*error=runtime->error();return QJsonObject{{"id",id}};
    });
    host.add("teams.participation-list", {"task"}, [runtime](const QJsonObject &p,QString *){
        runtime->reload();return QJsonObject{{"items",QJsonArray::fromVariantList(runtime->taskParticipationRequests(p["task"].toString()))}};
    });
    host.add("teams.participation-open-request", {"id"}, [runtime](const QJsonObject &p,QString *error){
        const auto result=runtime->openParticipationNotice(p["id"].toString());
        if(result.contains("error"))*error=result["error"].toString();return QJsonObject::fromVariantMap(result);
    });
    host.add("teams.participation-get", {"task"}, [runtime](const QJsonObject &p,QString *error){
        runtime->reload();const auto result=runtime->humanParticipation(p["task"].toString());
        if(result.contains("error"))*error=result["error"].toString();return QJsonObject::fromVariantMap(result);
    });
    host.add("teams.participation-open", {"task"}, [runtime](const QJsonObject &p,QString *error){
        const auto result=runtime->openHumanParticipation(p["task"].toString());
        if(result.contains("error"))*error=result["error"].toString();return QJsonObject::fromVariantMap(result);
    });
    host.add("teams.participation-timing", {"id","remindSeconds","escalateSeconds"}, [runtime](const QJsonObject &p,QString *error){
        const bool ok=ipc::integer(p["remindSeconds"],60,604800)&&ipc::integer(p["escalateSeconds"],120,1209600)&&
            runtime->configureParticipationTiming(p["id"].toString(),p["remindSeconds"].toInt(),p["escalateSeconds"].toInt());
        if(!ok)*error=runtime->error().isEmpty()?QStringLiteral("提醒与升级时间无效。"):runtime->error();return QJsonObject{{"ok",ok}};
    });
    host.add("teams.participation-clear", {"session"}, [runtime](const QJsonObject &p,QString *error){
        const bool ok = runtime->clearParticipationTag(p["session"].toString());
        if (!ok) *error = runtime->error().isEmpty() ? QStringLiteral("会话扩展保存失败。") : runtime->error();
        return QJsonObject{{"ok",ok}};
    });
    host.add("teams.runtime", {}, [runtime](const QJsonObject &, QString *error) {
        runtime->reload();
        if (!runtime->error().isEmpty())
            *error = runtime->error();
        const auto data = runtime->publicSnapshot();
        return QJsonObject{{"revision", data["revision"]},
                           {"writable", runtime->writable() ? 1 : 0},
                           {"bindings", data["bindings"].toArray().size()},
                           {"tasks", data["tasks"].toArray().size()},
                           {"messages", data["messages"].toArray().size()}};
    });
    host.add("teams.runtime-list", {"collection", "limit", "after"},
             [runtime](const QJsonObject &p, QString *error) {
                 runtime->reload();
                 if (!runtime->error().isEmpty()) {
                     *error = runtime->error();
                     return QJsonObject{};
                 }
                 const auto data = runtime->publicSnapshot();
                 const auto collection = p["collection"].toString();
                 if (collection != "bindings" && collection != "tasks" && collection != "messages" && collection != "replanning" && collection != "workflowControls" && collection != "projectTasks" && collection != "requirements" && collection != "requirementFlows") {
                     *error = QStringLiteral("未知团队运行集合。");
                     return QJsonObject{};
                 }
                 // 先按原始标识分页，只整理当前页；返回前仍逐项剔除内部输入与交付凭据。
                 auto paging = p;
                 paging.remove("collection");
                 auto page = control::paginate(data[collection].toArray(), paging, error);
                 if (page.isEmpty()) return page;
                 QJsonArray rows;
                 for (const auto &v : page.value("items").toArray()) {
                     auto r = v.toObject();
                     r.remove("prompt");
                     r.remove("executionSnapshot");
                     r.remove("employeeConfiguration");
                     r.remove("deliveryFiles");
                     r.remove("result");
                     if (r.contains("text"))
                         r["text"] = r["text"].toString().left(256);
                     rows.append(r);
                 }
                 page["items"] = rows;
                 return page;
             });
    host.add("teams.runtime-get", {"collection", "id"}, [runtime](const QJsonObject &p, QString *error) {
        runtime->reload();
        if (!runtime->error().isEmpty()) {
            *error = runtime->error();
            return QJsonObject{};
        }
        const auto collection = p["collection"].toString();
        if (collection != "bindings" && collection != "tasks" && collection != "messages" && collection != "replanning" && collection != "workflowControls" && collection != "projectTasks" && collection != "requirements" && collection != "requirementFlows") {
            *error = QStringLiteral("未知团队运行集合。");
            return QJsonObject{};
        }
        const auto rows = runtime->publicSnapshot().value(collection).toArray();
        for (const auto &v : rows)
            if (v.toObject()["id"].toString() == p["id"].toString()) {
                auto row = v.toObject();
                // 文件指纹属于内部核对凭据，通用运行记录不提供额外路径索引。
                row.remove("deliveryFiles");
                return row;
            }
        *error = QStringLiteral("团队运行记录不存在。");
        return QJsonObject{};
    });
    host.add("teams.binding-action", {"binding", "state"}, [runtime](const QJsonObject &p, QString *error) {
        if (!ipc::integer(p["state"], 0, 1) ||
            !runtime->bindingAction(p["binding"].toString(), p["state"].toInt()))
            *error = runtime->error().isEmpty() ? QStringLiteral("绑定操作无效。") : runtime->error();
        return QJsonObject{{"ok", error->isEmpty()}};
    });
    host.add("teams.message-ack", {"message", "recipient"}, [runtime](const QJsonObject &p, QString *error) {
        if (!runtime->acknowledge(p["message"].toString(), p["recipient"].toString()))
            *error = runtime->error();
        return QJsonObject{{"ok", error->isEmpty()}};
    });
    host.add("teams.bind", {"assignment", "grant", "workspace", "session", "profile"},
             [runtime](const QJsonObject &p, QString *error) {
                 const auto id = runtime->bind(p.toVariantMap());
                 if (id.isEmpty())
                     *error = runtime->error();
                 return QJsonObject{{"id", id}};
             });
    host.add("teams.task-create",
             {"binding", "title", "prompt", "dependencies", "run", "kind", "timeoutSeconds"},
             [runtime](const QJsonObject &p, QString *error) {
                 const auto id = runtime->createTask(p.toVariantMap());
                 if (id.isEmpty())
                     *error = runtime->error();
                 return QJsonObject{{"id", id}};
             });
    host.add("teams.workflow-action", {"workflow","operation"}, [runtime](const QJsonObject&p,QString*error) {
        if(!ipc::integer(p["operation"],1,3)){*error=QStringLiteral("批次操作参数无效。");return QJsonObject{};}
        const bool ok=runtime->workflowAction(p["workflow"].toString(),p["operation"].toInt());if(!ok)*error=runtime->error();return QJsonObject{{"ok",ok}};
    });
    host.add("teams.workflow-show", {"workflow"}, [runtime](const QJsonObject&p,QString*error) {
        runtime->reload();if(!runtime->error().isEmpty()){*error=runtime->error();return QJsonObject{};}
        const auto details=runtime->workflowDetails(p["workflow"].toString());if(details.isEmpty())*error=QStringLiteral("执行批次不存在。");return QJsonObject::fromVariantMap(details);
    });
    host.add("teams.replanning", {"workflow","planner","limit","state"}, [runtime](const QJsonObject &p,QString *error){
        const bool ok=ipc::integer(p["limit"],1,3)&&ipc::integer(p["state"],0,1)&&runtime->configureReplanning(p["workflow"].toString(),p["planner"].toString(),p["limit"].toInt(),p["state"].toInt());if(!ok)*error=runtime->error().isEmpty()?QStringLiteral("重规划参数无效。"):runtime->error();return QJsonObject{{"ok",ok}};
    });
    host.add("teams.review-changes", {"task","feedback"}, [runtime](const QJsonObject &p,QString *error){
        const bool ok=runtime->requestChanges(p["task"].toString(),p["feedback"].toString());if(!ok)*error=runtime->error();return QJsonObject{{"ok",ok}};
    });
    host.add("teams.plan-template", {}, [runtime](const QJsonObject &, QString *) { return QJsonObject{{"json", runtime->planTemplate()}}; });
    host.add("teams.plan-preview", {"goal", "json"}, [runtime](const QJsonObject &p, QString *error) {
        const auto value=runtime->previewPlan(p["goal"].toString(),p["json"].toString());if(value.isEmpty())*error=runtime->error();return QJsonObject::fromVariantMap(value);
    });
    host.add("teams.plan-create", {"goal", "json", "projectTask", "requirement"}, [runtime](const QJsonObject &p, QString *error) {
        const auto id=runtime->createPlan(p["goal"].toString(),p["json"].toString(),p["projectTask"].toString(),p["requirement"].toString());if(id.isEmpty())*error=runtime->error();return QJsonObject{{"id",id}};
    });
    host.add("teams.requirement-flow-create", {"record"}, [runtime](const QJsonObject &p, QString *error) {
        const auto id=runtime->createRequirementFlow(p["record"].toObject().toVariantMap());
        if(id.isEmpty())*error=runtime->error();return QJsonObject{{"id",id}};
    });
    host.add("teams.requirement-flow-action", {"id","operation"}, [runtime](const QJsonObject &p, QString *error) {
        if(!ipc::integer(p["operation"],1,10) || !runtime->requirementFlowAction(p["id"].toString(),p["operation"].toInt()))*error=runtime->error().isEmpty()?QStringLiteral("需求流程操作无效。"):runtime->error();return QJsonObject{{"ok",error->isEmpty()}};
    });
    host.add("teams.requirement-metrics", {"id"}, [runtime](const QJsonObject &p,QString *) {
        return QJsonObject::fromVariantMap(runtime->requirementMetrics(p["id"].toString()));
    });
    host.add("teams.requirement-flow-details", {"id"}, [runtime](const QJsonObject &p, QString *error) {
        runtime->reload();const auto details=runtime->requirementFlowDetails(p["id"].toString());
        if(details.isEmpty())*error=runtime->error().isEmpty()?QStringLiteral("需求流程不存在。"):runtime->error();return QJsonObject::fromVariantMap(details);
    });
    host.add("teams.version-save", {"record"}, [runtime](const QJsonObject &p, QString *error) {
        const auto id=runtime->saveProjectVersion(p["record"].toObject().toVariantMap());
        if(id.isEmpty())*error=runtime->versionError();return QJsonObject{{"id",id}};
    });
    host.add("teams.version-board", {"project"}, [runtime](const QJsonObject &p, QString *error) {
        runtime->reload();if(!runtime->versionError().isEmpty())*error=runtime->versionError();
        return QJsonObject{{"items",QJsonArray::fromVariantList(runtime->projectVersionBoard(p["project"].toString()))}};
    });
    host.add("teams.employee-overview", {"project","team"}, [runtime](const QJsonObject &p, QString *){return QJsonObject{{"items",QJsonArray::fromVariantList(runtime->employeeOverview(p["project"].toString(),p["team"].toString()))}};});
    host.add("teams.employee-contexts", {"member", "project"}, [runtime](const QJsonObject &p, QString *) {
        return QJsonObject{{"items", QJsonArray::fromVariantList(runtime->employeeConversationContexts(p["member"].toString(), p["project"].toString()))}};
    });
    host.add("teams.employee-conversation", {"member", "binding"}, [runtime](const QJsonObject &p, QString *error) {
        const auto result = runtime->openEmployeeConversation(p["member"].toString(), p["binding"].toString());
        if (result.contains("error")) *error = result["error"].toString();
        return QJsonObject::fromVariantMap(result);
    });
    // 协议只提供差异读取；确认句柄不离开本地界面，后台工具不能把模型文本当成审批。
    host.add("teams.configuration-proposal-preview", {"session", "message"}, [runtime](const QJsonObject &p, QString *error) {
        auto result=runtime->previewConfigurationProposal(p["session"].toString(),p["message"].toString());
        result.remove("token");
        result.remove("skillRequest");
        result.remove("skillProject");
        result.remove("exchange"); // 经验摘要仅供当前本机用户预览，不能经配置工具泄露给模型。
        if(result.contains("error"))*error=result["error"].toString();
        return QJsonObject::fromVariantMap(result);
    });
    host.add("teams.configuration-contexts", {"kind", "owner", "project"}, [runtime](const QJsonObject &p, QString *) {
        const auto kind = p["kind"].toDouble(-1);
        if (kind != p["kind"].toInt(-2)) return QJsonObject{{"items", QJsonArray{}}};
        return QJsonObject{{"items", QJsonArray::fromVariantList(runtime->configurationConversationContexts(int(kind), p["owner"].toString(), p["project"].toString()))}};
    });
    host.add("teams.configuration-conversation", {"kind", "owner", "binding"}, [runtime](const QJsonObject &p, QString *error) {
        if (!p["kind"].isDouble() || p["kind"].toDouble() != p["kind"].toInt(-1)) {
            *error = QStringLiteral("主会话归属类型必须是数字枚举。"); return QJsonObject{};
        }
        const auto result = runtime->openConfigurationConversation(p["kind"].toInt(), p["owner"].toString(), p["binding"].toString());
        if (result.contains("error")) *error = result["error"].toString();
        return QJsonObject::fromVariantMap(result);
    });
    host.add("teams.employee-tasks", {"member","project","before"}, [runtime](const QJsonObject &p, QString *error){const auto result=runtime->employeeTasks(p["member"].toString(),p["project"].toString(),p["before"].toString());if(result.contains("error"))*error=result["error"].toString();return QJsonObject::fromVariantMap(result);});
    host.add("teams.employee-details", {"member","task","after"}, [runtime](const QJsonObject &p, QString *error){const auto result=runtime->employeeTaskDetails(p["member"].toString(),p["task"].toString(),p["after"].toString());if(result.contains("error"))*error=result["error"].toString();return QJsonObject::fromVariantMap(result);});
    host.add("teams.node-details", {"release","task","after"}, [runtime](const QJsonObject &p, QString *error) {
        const auto result=runtime->projectNodeDetails(p["release"].toString(),p["task"].toString(),p["after"].toString());
        if(result.contains("error"))*error=result.value("error").toString();
        return QJsonObject::fromVariantMap(result);
    });
    host.add("teams.employee-document-versions", {"member","task"}, [runtime](const QJsonObject &p, QString *) {
        runtime->reload();return QJsonObject{{"items",QJsonArray::fromVariantList(runtime->employeeDocumentVersions(p["member"].toString(),p["task"].toString()))}};
    });
    host.add("teams.employee-document-annotate", {"member","record"}, [runtime](const QJsonObject &p, QString *error) {
        const bool ok=runtime->annotateEmployeeDocument(p["member"].toString(),p["record"].toObject().toVariantMap());
        if(!ok)*error=runtime->versionError();return QJsonObject{{"ok",ok}};
    });
    host.add("teams.version-document", {"release","task"}, [runtime](const QJsonObject &p, QString *error) {
        runtime->reload();const auto doc=runtime->projectVersionDocument(p["release"].toString(),p["task"].toString());
        if(doc.isEmpty())*error=QStringLiteral("节点文档不存在或尚未完成。");return QJsonObject::fromVariantMap(doc);
    });
    host.add("teams.version-annotate", {"record"}, [runtime](const QJsonObject &p, QString *error) {
        const bool ok=runtime->annotateProjectDocument(p["record"].toObject().toVariantMap());
        if(!ok)*error=runtime->versionError();return QJsonObject{{"ok",ok}};
    });
    host.add("teams.requirement-save", {"record"}, [runtime](const QJsonObject &p, QString *error) {
        const auto id = runtime->saveRequirement(p["record"].toObject().toVariantMap());
        if (id.isEmpty()) *error = runtime->error();
        return QJsonObject{{"id", id}};
    });
    host.add("teams.task-requirement", {"task", "requirement"}, [runtime](const QJsonObject &p, QString *error) {
        const bool ok = runtime->attachTaskRequirement(p["task"].toString(), p["requirement"].toString());
        if (!ok) *error = runtime->error();
        return QJsonObject{{"ok", ok}};
    });
    host.add("teams.task-organize", {"record"}, [runtime](const QJsonObject &p, QString *error) {
        if (!p["record"].isObject() || !runtime->organizeTask(p["record"].toObject().toVariantMap()))
            *error = runtime->error().isEmpty() ? QStringLiteral("请提供项目任务归属记录。") : runtime->error();
        return QJsonObject{{"ok", error->isEmpty()}};
    });
    host.add("teams.plan-approve", {"workflow"}, [runtime](const QJsonObject &p, QString *error) {
        const bool ok=runtime->approvePlan(p["workflow"].toString());if(!ok)*error=runtime->error();return QJsonObject{{"ok",ok}};
    });
    host.add("teams.plan-request", {"binding", "goal"}, [runtime](const QJsonObject &p, QString *error) {
        const auto id=runtime->requestPlan(p["binding"].toString(),p["goal"].toString());if(id.isEmpty())*error=runtime->error();return QJsonObject{{"id",id}};
    });
    host.add("teams.workflows", {}, [runtime](const QJsonObject &, QString *error) {
        runtime->reload();if(!runtime->error().isEmpty())*error=runtime->error();return QJsonObject{{"items",QJsonArray::fromVariantList(runtime->workflows())}};
    });
    host.add("teams.task-action", {"task", "action"}, [runtime](const QJsonObject &p, QString *error) {
        if (!ipc::integer(p["action"], 1, 7) || !runtime->action(p["task"].toString(), p["action"].toInt()))
            *error = runtime->error().isEmpty() ? QStringLiteral("任务操作无效。") : runtime->error();
        return QJsonObject{{"ok", error->isEmpty()}};
    });
    host.add("teams.message-send", {"id", "sender", "recipient", "text"},
             [runtime](const QJsonObject &p, QString *error) {
                 const auto id = runtime->sendMessage(p.toVariantMap());
                 if (id.isEmpty())
                     *error = runtime->error();
                 return QJsonObject{{"id", id}};
             });
    host.add("teams.list", {"collection", "limit", "after"},
             [directory](const QJsonObject &params, QString *error) {
                 directory->reload();
                 if (!directory->error().isEmpty()) {
                     *error = directory->error();
                     return QJsonObject{};
                 }
                 const auto data = QJsonObject::fromVariantMap(directory->data());
                 const auto collection = params["collection"].toString();
                 if (!data[collection].isArray()) {
                     *error = QStringLiteral("未知团队配置集合。");
                     return QJsonObject{};
                 }
                 auto paging = params;
                 paging.remove("collection");
                 auto result = control::paginate(data[collection].toArray(), paging, error);
                 result["revision"] = data["revision"];
                 return result;
             });
    host.add("teams.put", {"collection", "record", "revision"},
             [directory](const QJsonObject &params, QString *error) {
                 if (!ipc::integer(params["revision"], 0, 999999999) || !params["record"].isObject()) {
                     *error = QStringLiteral("团队保存参数无效。");
                     return QJsonObject{};
                 }
                 // RPC 与桌面使用同一仓储锁和修订检查，旧客户端不能覆盖新版本。
                 directory->reload();
                 if (!directory->put(params["collection"].toString(),
                                     params["record"].toObject().toVariantMap(),
                                     params["revision"].toInt())) {
                     *error = directory->error();
                     return QJsonObject{};
                 }
                 return QJsonObject{{"revision", directory->data().value("revision").toInt()}};
             });
    host.add("teams.preview", {"member"}, [directory](const QJsonObject &params, QString *error) {
        const auto result = directory->previewExecution(params["member"].toString());
        if (!result.value("ok").toBool()) {
            *error = result.value("error").toString();
            return QJsonObject{};
        }
        return QJsonObject::fromVariantMap(result);
    });
}
} // namespace exagent::builtin
