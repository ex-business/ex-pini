#include "runtime/workflow/delivery_plan.h"
#include "domain/content/content_block.h"
#include "plugins/network_workers/protocol.h"
#include "plugins/team_directory/orchestration/delivery/rework_feedback.h"
#include "plugins/team_directory/orchestration/node_effort.h"
#include "plugins/team_directory/employees/employee_configuration_store.h"
#include "plugins/team_directory/skills/skill_catalog.h"
#include "plugins/team_directory/orchestration/delivery/delivery_cycle.h"
#include "runtime/workflow/engine.h"
#include "flow_recovery.h"
#include "graph_retrospective.h"
#include "plugins/team_directory/orchestration/delivery/delivery_lineage.h"
#include "plugins/team_directory/projects/project_routes.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/team_runtime.h"
#include "runtime/workflow/graph_execution.h"
#include "plugins/team_directory/orchestration/requirements/project_requirement.h"
#include "plugins/team_directory/orchestration/requirements/project_task.h"
#include "plugins/team_directory/orchestration/requirements/requirement_flow.h"
#include "workflow_control.h"
#include "delivery/delivery_evidence.h"
#include "delivery/browser_job.h"
#include <QJsonDocument>
#include <QStandardPaths>
#include <QFileInfo>
#include <QFile>
#include <QLoggingCategory>
namespace exagent::teams {
using namespace runtime_detail;
using workflow::token;
namespace {
QJsonObject node(const QJsonObject &graph, const QString &id) {
  for (const auto &v : graph["nodes"].toArray())
    if (v.toObject()["id"] == id)
      return v.toObject();
  return {};
}
QJsonArray exits(const QJsonObject &graph, const QString &id) {
  QJsonArray out;
  for (const auto &v : graph["edges"].toArray())
    if (v.toObject()["from"] == id)
      out.append(v);
  return out;
}
// 预检和补验共用宿主的文件、截图与交互记录校验。预检不产生验收结论。
bool browserRecordReady(const QString &cwd, const QJsonObject &source, const QString &taskId) {
  const auto prefix = QStringLiteral("evidence/") + taskId;
  const auto record = prefix + ".json";
  const auto digest = orchestration::supplementalDigest(cwd,record);
  if (digest.isEmpty()) return false;
  const auto shot = prefix + ".png";
  const auto entry = source["result"].toString().trimmed().section('\n',-2,-2).mid(12).trimmed();
  return orchestration::browserProofMatches(cwd, {{"record",record},{"recordHash",digest},
      {"screenshot",shot},{"imageHash",orchestration::supplementalDigest(cwd,shot)}},
      source["deliveryFiles"].toObject(),{entry});
}

// 只识别本批次调度器写入的重规划标记，重启后仍可区分普通需求返工和最后一次复盘。
bool isReplan(const QJsonObject &run,const QJsonObject &n,const QJsonArray &deps) {
  if (deliveryPlan::stage(n)!=deliveryPlan::Stage::Requirements || deps.isEmpty()) return false;
  for (const auto &v : run["history"].toArray()) {
    const auto event=v.toObject();
    if (event["state"]==0 && event["task"]==deps.last() && event["target"]==n["id"]) return true;
  }
  return false;
}

// 运行中恢复和返工不能绕过评审。只认最新产出对应的、已被调度器采纳的通过报告。
bool gatesSatisfied(const QJsonObject &root,const QJsonObject &run,const QJsonObject &n,const QJsonArray &deps) {
  using deliveryPlan::Stage;
  const auto stage=deliveryPlan::stage(n);
  if (stage!=Stage::Design && stage!=Stage::Development && stage!=Stage::Acceptance) return true;
  QHash<int,QString> latest;
  QSet<QString> accepted;
  const auto graph=run["graph"].toObject();
  for (const auto &v : run["history"].toArray()) {
    const auto event=v.toObject();
    const auto id=event["task"].toString();
    if (event["state"]!=4 || id.isEmpty() || !deps.contains(id)) continue;
    const auto s=deliveryPlan::stage(node(graph,event["node"].toString()));
    latest[int(s)]=id;
    if (!event.contains("target")) accepted.insert(id);
  }
  for (auto s : {Stage::RequirementReview,Stage::DesignReview}) {
    if (s==Stage::DesignReview && (stage==Stage::Design || n["deliveryMode"]==int(deliveryPlan::Mode::Service))) continue;
    const auto id=latest.value(int(s));
    const auto source=latest.value(int(s)-1);
    const auto task=find(root,"tasks",id);
    const auto proof=delivery::receipt(task);
    if (source.isEmpty() || !accepted.contains(id) || task["state"]!=4 || proof["target"]!=source ||
        proof["decision"]!=int(orchestration::VerificationDecision::Passed) ||
        proof["checked"].toArray().isEmpty() || !proof["missing"].toArray().isEmpty()) return false;
  }
  return true;
}

using workflow::appendUnique;
void history(QJsonObject &run, const QJsonObject &t, int state, const QString &target = {}) {
  auto rows = run["history"].toArray();
  QJsonObject event{{"node", t["node"]},
                          {"state", state},
                          {"task", t["task"]},
                          {"at", now()}};
  // 循环和并行不能用相邻事件反推分支。只记录目标，显示时查批次快照，不复制任务正文。
  if (!target.isEmpty())
    event["target"] = target;
  rows.append(event);
  run["history"] = rows;
}
const auto accessPausePrefix = QStringLiteral("专属会话已开启完全访问：");
void fail(QJsonObject &run, const QString &why, int state = 5) {
  run["state"] = state;
  run["detail"] = why.left(4096);
  run["updatedAt"] = now();
}
// 失败、人工拒绝和取消共用同一收敛规则；停止确认前仍保留运行任务及租约。
bool setGraphControl(QJsonObject &root, const QJsonObject &run, int state,
                     QString *error) {
  const auto id = run["id"].toString();
  bool hasTasks = false;
  auto tasks = root["tasks"].toArray();
  for (qsizetype i = 0; i < tasks.size(); ++i) {
    auto t = tasks[i].toObject();
    if (t["workflow"] != id)
      continue;
    hasTasks = true;
    if (state == 2 && (t["state"] == 0 || t["state"] == 1 || t["state"] == 8)) {
      t["state"] = 6;
      t["updatedAt"] = now();
      tasks[i] = t;
    }
  }
  root["tasks"] = tasks;
  if (!hasTasks)
    return true;
  const QJsonObject record{{"id", id},
                           {"state", state},
                           {"detail", run["detail"].toString().left(1024)},
                           {"updatedAt", now()}};
  if (replace(root, "workflowControls", record))
    return true;
  auto controls = root["workflowControls"].toArray();
  if (controls.size() >= 256) {
    *error = QStringLiteral("批次控制记录已达上限，未继续派发。");
    return false;
  }
  controls.append(record);
  root["workflowControls"] = controls;
  return true;
}
} // namespace
QStringList TeamRuntime::validateWorkflowGraph(const QVariantMap &graph) const {
  return orchestration::validateExecutionGraph(
      QJsonObject::fromVariantMap(graph));
}
QVariantMap TeamRuntime::workflowGraphTaskTarget(const QString &runId,
                                                  const QString &taskId) {
  const auto run = find(m_data, "graphRuns", runId),
             task = find(m_data, "tasks", taskId);
  if (run.isEmpty() || task.isEmpty() || task["workflow"] != runId ||
      task["project"] != run["project"])
    return {{"error", QStringLiteral("执行不属于当前流程批次。")}};
  // 只返回本批次冻结员工的消息起点，实际成果仍通过详情入口独立授权。
  return projectEmployeeTask(task["executionSnapshot"].toObject()["member"].toString(),
                             taskId, {}, true);
}
QVariantMap TeamRuntime::workflowGraphTaskDetails(const QString &runId,
                                                  const QString &taskId) {
  const auto run = find(m_data, "graphRuns", runId),
             task = find(m_data, "tasks", taskId);
  if (run.isEmpty() || task.isEmpty() || task["workflow"] != runId ||
      task["project"] != run["project"])
    return {{"error", QStringLiteral("执行不属于当前流程批次。")}};
  auto details = employeeTaskDetails(
      task["executionSnapshot"].toObject()["member"].toString(), taskId, {});
  // 仅向有原文权限的调用者返回缺项，补验证据不覆盖原始报告。
  if (!details.value("document").toMap().value("digest").toString().isEmpty()) {
    // 只在责任任务的已授权详情中展示，同工作区的审核原文仍受实时成果权限控制。
    const auto binding = find(m_data,"bindings",task["binding"].toString());
    LocalAssignmentContext reader;
    QString reason;
    if (context(binding["assignment"].toString(),binding["grant"].toString(),task["workspace"].toString(),
                "artifact.read",&reader,&reason) && reader.execution.memberId == task["executionSnapshot"].toObject()["member"].toString() &&
        reader.projectId == task["project"].toString() && binding["workspace"] == task["workspace"]) {
      const auto note = delivery::reworkFeedback(m_data,task,binding,delivery::FeedbackUse::Detail,8192);
      if (!note.isEmpty()) details["reworkFeedback"] = note;
    }
    const auto report = delivery::receipt(task);
    if (!report.isEmpty() && !delivery::dispatchedNode(run,task).isEmpty()) {
      auto status = delivery::focus(m_data,run,task);
      status.remove("report");
      QJsonArray resolved;
      for (auto item : report["missing"].toArray())
        if (!status["missing"].toArray().contains(item)) resolved.append(item);
      status["resolved"] = resolved;
      details["verification"] = status.toVariantMap();
    }
  }
  return details;
}
// 流程状态用于暂停和取消，不用它推断是否正消耗模型额度。多分支优先展示须处理的等待。
static void describeWait(QVariantMap &view, const QJsonObject &run, const QHash<QString, QJsonObject> &tasks,
                         const QSet<QString> &approvals) {
  if (run["state"] != int(orchestration::GraphRunState::Running)) return;
  bool queued = false, executing = false;
  for (auto v : run["tokens"].toArray()) {
    const auto t = v.toObject();
    if (t["state"] == int(orchestration::GraphTokenState::Approval)) {
      view["approvalPending"] = 1;
      return;
    }
    if (t["state"] != int(orchestration::GraphTokenState::Task)) continue;
    const auto id = t["task"].toString();
    if (t.contains("wait")) view["waitReason"] = t["wait"].toInt();
    if (approvals.contains(id)) view["toolApprovalPending"] = 1;
    const auto state = tasks.value(id)["state"].toInt();
    queued |= state == int(TeamTaskState::Queued);
    executing |= state == int(TeamTaskState::Starting) || state == int(TeamTaskState::Running);
  }
  if (queued && !executing) view["queuePending"] = 1;
}

QVariantMap TeamRuntime::workflowGraphRunDetails(const QString &id) const {
  auto run = find(m_data, "graphRuns", id);
  if (run.isEmpty() ||
      !m_host.chat.projects()->catalog.find(run["project"].toString()))
    return {{"error", QStringLiteral("流程运行不存在或项目不可用。")}};
  QHash<QString,QJsonObject> currentTasks;
  auto tokens = run["tokens"].toArray();
  // 运行令牌保留恢复位置；展示读取任务最新状态，取消后不把旧等待令牌误显示成执行中。
  for (qsizetype i = 0; i < tokens.size(); ++i) {
    auto t = tokens[i].toObject();
    // 恢复凭据仅供调度内部消费，不能通过图详情回传。
    t.remove("resumeNote");
    t.remove("observed");
    if (!t["task"].toString().isEmpty()) {
      const auto task = find(m_data, "tasks", t["task"].toString());
      currentTasks.insert(t["task"].toString(),task);
      t["taskState"] = task["state"];
      const auto id = task["id"].toString();
      // 断点重排不能把上次的执行时长累加到本次排队。
      const auto created = QDateTime::fromString(task[task["checkpoints"].toArray().isEmpty()?"createdAt":"updatedAt"].toString(),Qt::ISODateWithMs);
      const auto started = QDateTime::fromString(task["startedAt"].toString(),Qt::ISODateWithMs);
      const auto time = QDateTime::currentDateTimeUtc();
      if (task["state"] == int(TeamTaskState::Queued)) {
        if (m_queueReasons.contains(id)) t["queueReason"] = int(m_queueReasons.value(id));
        if (created.isValid()) t["queueMs"] = qMax<qint64>(0,created.msecsTo(time));
        const auto blocker = m_queueBlockers.value(id);
        if (!blocker.isEmpty()) {
          const auto owner = find(m_data,"tasks",blocker);
          const auto source = delivery::dispatchedNode(run,owner);
          if (!source.isEmpty()) {
            t["blockedByNode"] = source;
            // 同一节点可能执行多轮，协作栏只定位本批实际持有资源的任务。
            if (owner["workflow"]==run["id"] && owner["project"]==run["project"])
              t["blockedByTask"] = blocker;
          }
        }
      }
      if (!delivery::collectionSource(m_data,run,t["node"].toString(),task["dependencies"].toArray()).isEmpty())
        t["collecting"] = 1;
      if (task["state"] == int(TeamTaskState::Running)) {
        const auto session = executionSession(task, find(m_data, "bindings", task["binding"].toString()));
        const auto runId = task["run"].toString();
        t["approvalWaitMs"] = m_host.chat.agent()->approvalWaitMs(session, runId);
        if (started.isValid())
          t["executionMs"] = qMax<qint64>(0,started.msecsTo(time) - t["approvalWaitMs"].toInteger());
        t["approvalPending"] = m_host.chat.agent()->awaitingApproval(session, runId) ? 1 : 0;
      }
    }
    tokens[i] = t;
  }
  run["tokens"] = tokens;
  QHash<QString,QVariantMap> outcomes;
  delivery::origins(m_data,run["project"].toString(),&outcomes,run);
  // 缺项原文只能通过已授权的任务详情读取，不能经 CLI 批次详情或旧目标旁路读取。
  if (run.contains("focus")) run["goal"] = QStringLiteral("仅补验缺项");
  run.remove("focus");
  run.remove("deliveryVerdict");
  // 绑定设置摘要只用于内部校验，不能由会话或 CLI 当作授权依据。
  auto snapshots = run.value("snapshots").toObject();
  for (auto it = snapshots.begin(); it != snapshots.end(); ++it) {
    auto snapshot = it.value().toObject();
    if (!snapshot.contains("batch")) continue;
    auto batch = snapshot.value("batch").toObject();
    batch.remove("settings");
    snapshot["batch"] = batch;
    it.value() = snapshot;
  }
  run["snapshots"] = snapshots;
  auto details = run.toVariantMap();
  if (run.contains("localWeb")) {
    auto info=details.value("localWeb").toMap();
    info.remove("root");
    details["localWeb"]=info;
  }
  details.insert(outcomes.value(id));
  describeWait(details,run,currentTasks,m_pendingToolApprovals);
  const auto review = find(m_data,"tasks",details.value("deliveryTask").toString());
  if (!run.contains("evidenceSource") && review.contains("deliveryFiles") && !review.contains("parallel") &&
      !run.contains("deliveryVerdict") && details.value("deliveryDecision").toInt() == int(orchestration::VerificationDecision::Passed))
    details["revisionReviewAvailable"] = 1;
  // 按真实派发逐轮展示。预检、排队与失败的提交都不算已注入，成果证据只归属任务。
  QVariantList records;
  for (const auto &event : run["history"].toArray()) {
    const auto entry = event.toObject();
    if (entry["state"] != 1) continue;
    const auto task = find(m_data, "tasks", entry["task"].toString());
    if (task.isEmpty() || task["workflow"] != id) continue;
    const bool submitted = !task["run"].toString().isEmpty();
    QStringList ids, skipped;
    QJsonArray injected;
    if (submitted) {
      for (const auto &group : {task["employeeConfiguration"].toObject()["skills"].toArray(),
                                task["executionSnapshot"].toObject()["skills"].toArray(),task["scopeSkills"].toArray()})
        for (const auto &pin : group) {
          if (!injected.contains(pin)) injected.append(pin);
          ids << pin.toObject()["id"].toString();
        }
      ids.removeDuplicates();
      for (const auto &pin : run["optionalSkills"].toObject()[entry["node"].toString()].toArray())
        if (!task["scopeSkills"].toArray().contains(pin)) skipped << pin.toObject()["id"].toString();
    }
    records << QVariantMap{{"node",entry["node"].toString()},{"task",task["id"].toString()},
                           {"injected",ids},{"injectedRefs",injected.toVariantList()},{"skipped",skipped},{"submitted",submitted?1:0},
                           {"evidence",task["state"]==4 && (task.contains("receiptDigest") ||
                              !task["deliveryFiles"].toObject().isEmpty()) ? 1:0}};
  }
  // 只投影最新独立验收实际引用的技能和检查序号。复验未通过时不沿用旧版本的技能结论。
  for (qsizetype i=records.size(); i>0; --i) {
    const auto check = records.at(i-1).toMap();
    if (!delivery::cycleCheck(run["graph"].toObject(),check["node"].toString())) continue;
    const auto reviewTask = find(m_data,"tasks",check["task"].toString());
    const auto report = delivery::receipt(reviewTask);
    // 报告自称通过仍可能因漏验被拒绝，只显示已推进流程的审核引用。
    bool accepted = false;
    for (const auto &v : run["history"].toArray()) {
      const auto event = v.toObject();
      if (event["task"] == reviewTask["id"] && event["node"] == check["node"].toString() &&
          event["state"] == 4 && !event.contains("target")) { accepted = true; break; }
    }
    if (!accepted) break;
    const auto links = report["skillChecks"].toArray();
    if (reviewTask["state"] != 4 || report["decision"] != int(orchestration::VerificationDecision::Passed) ||
        !report["missing"].toArray().isEmpty() || delivery::version(reviewTask).isEmpty() ||
        links.isEmpty() || links.size()>delivery::graphItemLimit) break;
    const auto dependencies = reviewTask["dependencies"].toArray();
    const auto count = report["checked"].toArray().size();
    for (auto &record : records) {
      auto row = record.toMap();
      const auto taskId = row["task"].toString();
      if (!dependencies.contains(taskId)) continue;
      QVariantMap checks;
      for (const auto &link : links) {
        const auto ref = link.toObject();
        const auto skill = ref["skill"].toString();
        const int index = ref["index"].toInt();
        if (ref["task"] == taskId && index>0 && index<=count && row["injected"].toStringList().contains(skill))
          checks[skill] = index;
      }
      if (!checks.isEmpty()) {
        row["skillChecks"] = checks;
        row["reviewTask"] = check["task"];
        record = row;
      }
    }
    break;
  }
  details["skillRecords"] = records;
  if (run["state"]==4 || run["state"]==5 || run["state"]==6)
    details["retrospective"]=orchestration::retrospective(m_data,run,m_host.chat.agent());
  return details;
}
QVariantList TeamRuntime::workflowGraphRuns(const QString &project) const {
  // 列表只传摘要；只有选中的批次读取图、令牌与历史，避免所有图随每次流式更新重新进入
  // QML。
  QVariantList rows;
  if (!m_host.chat.projects()->catalog.find(project))
    return rows;
  QHash<QString,QVariantMap> outcomes;
  const auto lineage = delivery::origins(m_data,project,&outcomes);
  QHash<QString,QJsonObject> currentTasks;
  for (auto v : m_data.value("tasks").toArray()) {
    const auto task = v.toObject();
    if (task["project"] == project) currentTasks.insert(task["id"].toString(), task);
  }
  for (const auto &v : m_data.value("graphRuns").toArray()) {
    const auto r = v.toObject();
    if (r["project"] != project)
      continue;
    QVariantMap summary;
    for (const auto &key : {"id", "project", "version", "goal", "state",
                            "detail", "createdAt", "updatedAt"})
      summary[key] = r[key].toVariant();
    if (r.contains("focus")) summary["goal"] = QStringLiteral("仅补验缺项");
    summary.insert(lineage.value(r["id"].toString()));
    summary.insert(outcomes.value(r["id"].toString()));
    describeWait(summary,r,currentTasks,m_pendingToolApprovals);
    rows.prepend(summary);
  }
  return rows;
}

QString TeamRuntime::startWorkflowGraph(const QString &project, int version,
                                        const QString &goal) {
  const auto saved = workflowGraph(project);
  const auto versions =
      QJsonArray::fromVariantList(saved.value("versions").toList());
  if (saved.contains("error") || version < 1 || version > versions.size() ||
      !text(goal, 4096)) {
    m_error = QStringLiteral("请选择已发布版本并填写4096字符以内的运行目标。");
    emit changed();
    return {};
  }
  const auto graph = versions[version - 1].toObject()["graph"].toObject();
  return launchResolvedGraph(project, version, goal, graph, {}, {});
}
QString TeamRuntime::startEvidenceGraph(const QString &project, int version,
                                        const QString &goal, const QString &run,
                                        const QString &task, bool focused) {
  // 补证只引用索引，不转发原文。先检查当前员工成果读取权限，再在写事务内核对来源。
  const auto saved = workflowGraph(project);
  const auto versions = saved.value("versions").toList();
  const auto parent = find(m_data,"graphRuns",run);
  if (saved.contains("error") || version < 1 || version > versions.size() ||
      !text(goal,4096) || parent["project"] != project || task.isEmpty() ||
      workflowGraphTaskDetails(run,task).value("document").toMap().value("digest").toString().isEmpty()) {
    m_error = QStringLiteral("成果当前不可读");
    emit changed();
    return {};
  }
  const auto graph = QJsonObject::fromVariantMap(versions.at(version-1).toMap().value("graph").toMap());
  return launchResolvedGraph(project,version,goal,graph,parent["team"].toString(),{},
                             {{"run",run},{"task",task}},focused);
}
// 需求图与补证图使用相同的可选回执。保留节点自定义格式，严禁根据输出改变审批状态。
QString TeamRuntime::deliveryPrompt(const QString &goal, const QJsonObject &node, bool linked,
                              bool focused, bool verifier) {
  auto prompt = QStringLiteral("流程目标\n%1\n\n节点任务\n%2\n%3\n\n如后续有条件分支，请在最终 JSON 对象中保留所需判定字段。")
                    .arg(goal.trimmed(), node["name"].toString(), node["prompt"].toString());
  // 需求和设计会跨阶段传递。只约束交接的冗余说明，不能为节省容量省略验收依据。
  const auto stage = deliveryPlan::stage(node);
  if (stage == deliveryPlan::Stage::Requirements || stage == deliveryPlan::Stage::Design)
    prompt += QStringLiteral("\n下游输入上限为 65,536 字符，含技能和全部前置成果。首稿建议在 6,000 字内，"
                             "整改只写变更、关联条款和复验方法。保留必需规则、关键素材和验收依据，"
                             "避免重复需求全文、完整会话、重复图稿和无关模板章节。");
  const auto hint = QStringLiteral("\n交付或验证时，若节点格式允许，请在末行提供 PINI_EVIDENCE={\"checked\":[\"已实际验证的项目及依据\"],\"missing\":[\"未验证项\"],\"changes\":[\"文件及变更前后差异\"]}。仅填事实，空项用空数组。若要求 JSON 则仅在允许时放入 evidence 字段，不改变原判定。");
  // 启动预检和派发共用同一段提示。终审要求单个对象，不能再附加末行标记。
  if (verifier)
    prompt += QStringLiteral("\n本节点供整体验收。只读核对全部交付，回复单个 JSON 对象，decision 为整数（1 通过、2 返工、3 缺证），summary 为摘要，evidence 包含 checked、missing、changes 三个字符串数组。非独立工作树须在 evidence.files 中列出全部实现文件相对工作区根目录的路径，排除报告、日志及临时文件。");
  else if (focused)
    prompt += QStringLiteral("\n仅将实际通过的缺项原样逐条列入 checked。未通过的保留在 missing 中，禁止改写交付文件。") + hint;
  else if (linked && !node.contains("deliveryStage") && prompt.size()+hint.size() <= 8192) prompt += hint;
  return prompt;
}

QString TeamRuntime::launchResolvedGraph(const QString &project, int version,
                                         const QString &goal,
                                         const QJsonObject &graph,
                                         const QString &expectedTeam,
                                         const QString &key, const QJsonObject &source, bool focused, const QString &webWorkspace) {
  const auto errors = orchestration::validateExecutionGraph(graph);
  if (!errors.isEmpty()) {
    m_error = errors.join('\n');
    emit changed();
    return {};
  }
  // 桌面、触发器、CLI 和补证共用此入口。标准交付必须由已核对项目绑定的需求生成批次键。
  if (key.isEmpty()) {
    for (const auto &node : graph["nodes"].toArray()) {
      if (!node.toObject().contains("deliveryStage")) continue;
      m_error = QStringLiteral("标准交付请先确认项目默认绑定，再经 flows.preview 和 flows.run 或 flows.deliver 启动。");
      emit changed();
      return {};
    }
  }
  const QString id = key.isEmpty() ? uuid() : key;
  if (!key.isEmpty() && !find(m_data, "graphRuns", id).isEmpty()) {
    m_error = QStringLiteral("本版需求已启动，请查看运行历史。");
    emit changed();
    return {};
  }
  if (!commit([&](QJsonObject &root, QString *error) {
        if (!webWorkspace.isEmpty()) {
          // 预览与入账之间若项目换绑、换版，保留需求但不能按旧图启动。
          const auto store=routes::load(error);
          if (!error->isEmpty()) return false;
          const auto binding=routes::config(store,project);
          bool same=false;
          for (const auto &v : binding["routes"].toArray()) {
            const auto route=v.toObject();
            if (route["intent"]==routes::Default && route["id"]==graph["templateId"] &&
                route["version"]==version) same=true;
          }
          if (!same || binding["team"]!=expectedTeam || binding["revision"]!=graph["bindingRevision"]) {
            *error=QStringLiteral("项目默认绑定已变化，请重新核对。");
            return false;
          }
        }
        QJsonObject pin;
        if (focused) {
          // 定向入口不能选择整套业务流程，也不能重复派发同一任务的在途补验。
          const auto nodes = graph["nodes"].toArray();
          const auto edges = graph["edges"].toArray();
          const auto edge = edges.isEmpty() ? QJsonObject{} : edges.first().toObject();
          if (source.isEmpty() || nodes.size()!=2 || edges.size()!=1 ||
              node(graph,edge["from"].toString())["kind"]!=int(orchestration::GraphNodeKind::Employee) ||
              node(graph,edge["to"].toString())["kind"]!=int(orchestration::GraphNodeKind::End)) {
            *error = QStringLiteral("请先发布仅含一名验证员工和结束节点的补验流程。");
            return false;
          }
          for (const auto &value : root["graphRuns"].toArray()) {
            const auto prior = value.toObject();
            const int state = prior["state"].toInt();
            if (prior["evidenceSource"] == source && state!=int(orchestration::GraphRunState::Complete) &&
                state!=int(orchestration::GraphRunState::Failed) && state!=int(orchestration::GraphRunState::Cancelled)) {
              *error = QStringLiteral("补验进行中");
              return false;
            }
          }
        }
        // 同一事务核对需求归属与验收冻结，普通项目图没有受信的需求批次标识。
        if (!key.isEmpty()) {
          auto requirement = graph["requirementId"].toString();
          auto r = find(root, "requirements", requirement);
          auto versions = r["versions"].toArray();
          if (r["project"] != project || versions.isEmpty() ||
              graph["requirementVersion"] != versions.size() ||
              versions.last().toObject()["state"] ==
                  int(orchestration::RequirementState::Accepted)) {
            *error = QStringLiteral("需求已验收或版本已变化。");
            return false;
          }
          for (auto v : root.value("requirementFlows").toArray()) {
            auto f = v.toObject();
            if (f["requirement"] == requirement &&
                f["revision"] == versions.size() &&
                f["state"] ==
                    int(orchestration::RequirementFlowState::Complete)) {
              *error = QStringLiteral("此需求版本已完成验收。");
              return false;
            }
          }
        }
        if (!find(root, "graphRuns", id).isEmpty() ||
            root["graphRuns"].toArray().size() >= 64) {
          *error = QStringLiteral(
              "图运行历史已达64项，请先导出后在资源管理中处理。");
          return false;
        }
        QJsonObject routes, snapshots, scoped, optional;
        QHash<QString,QJsonObject> employeeDefaults;
        QJsonObject plans;
        // 项目发布使用不可变版本中的决策，需求模板只读取自身命名空间。
        if (key.isEmpty()) {
          const auto saved = workflowGraph(project);
          const auto versions = QJsonArray::fromVariantList(saved.value("versions").toList());
          const auto release = versions.at(version - 1).toObject();
          if (saved.contains("error") || release["graph"] != graph || graph.contains("templateId")) {
            *error = QStringLiteral("流程版本或技能来源无效，未启动。");
            return false;
          }
          plans = release["skillPlan"].toObject()["nodes"].toObject();
        }
        const auto catalog=skills::load(error);
        if(!error->isEmpty())return false;
        QString team = expectedTeam, deliveryWorkspace, webRoot;
        // 每个员工节点必须唯一匹配当前项目的有效专属会话；不猜测工作区或扩大权限。
        for (const auto &v : graph["nodes"].toArray()) {
          const auto n = v.toObject();
          if (n["kind"] != 1)
            continue;
          const bool verifier = delivery::cycleCheck(graph, n["id"].toString());
          if (delivery::browserPreflight(n)) {
            const auto links = exits(graph,n["id"].toString());
            if (verifier || links.size()!=1 || !delivery::cycleCheck(graph,links.first().toObject()["to"].toString())) {
              *error = QStringLiteral("节点“%1”的前置取证必须直接连接独立验收。").arg(n["name"].toString());
              return false;
            }
          }
          // 终验与实施不能由同一员工自审。多个只读复验节点可沿用同一审核人。
          if (verifier) {
            for (const auto &other : graph["nodes"].toArray()) {
              const auto producer = other.toObject();
              if (producer["kind"] == int(orchestration::GraphNodeKind::Employee) &&
                  producer["employee"] == n["employee"] &&
                  !delivery::cycleCheck(graph, producer["id"].toString())) {
                *error = QStringLiteral("节点“%1”与“%2”需分别指定交付员工和独立验收员工。")
                    .arg(producer["name"].toString(), n["name"].toString());
                return false;
              }
            }
          }
          const auto prompt = deliveryPrompt(focused ? QStringLiteral("仅补验缺项") : goal, n,
                                             !key.isEmpty() || !source.isEmpty(), focused, verifier);
          // 在首个员工开始前计入返工引用和候选任务编号，避免最后一步才发现提示词超限。
          if (prompt.size() + delivery::reservePrompt(graph,n["id"].toString()) > 8192) {
            *error = QStringLiteral(
                         "目标与节点“%"
                         "1”的合成任务超过8192字符，请缩短目标或节点说明。")
                         .arg(n["name"].toString());
            return false;
          }
          QJsonObject chosen, snapshot;
          LocalAssignmentContext chosenContext;
          int matches = 0;
          for (const auto &b : root["bindings"].toArray()) {
            const auto binding = b.toObject();
            if (binding["project"] != project || binding["state"] != 1)
              continue;
            LocalAssignmentContext ctx;
            QString reason;
            if (validateBinding(binding, &ctx, &reason) &&
                ctx.execution.memberId == n["employee"].toString()) {
              chosen = binding;
              chosenContext = ctx;
              snapshot = freezeExecution(ctx.execution);
              ++matches;
            }
          }
          if (matches != 1) {
            *error =
                QStringLiteral(
                    "节点“%1”的员工需在当前项目恰有一个有效任职会话，当前匹配%"
                    "2个。请先在团队中绑定或停用多余绑定。")
                    .arg(n["name"].toString())
                    .arg(matches);
            return false;
          }
          if (n.contains("deliveryStage")) {
            const bool developer=deliveryPlan::stage(n)==deliveryPlan::Stage::Development;
            const auto settings=m_host.chat.agent()->teamSessionSettings(chosen["session"].toString());
            LocalAssignmentContext access;
            if ((!deliveryWorkspace.isEmpty() && deliveryWorkspace!=chosenContext.workspaceId) ||
                settings.value("write",-1).toInt()!=int(developer) || settings.value("fullAccess",-1).toInt()!=0 ||
                !context(chosen["assignment"].toString(),chosen["grant"].toString(),chosenContext.workspaceId,
                         developer?"artifact.write":"artifact.read",&access,error)) {
              *error=QStringLiteral("节点“%1”工作区或授权不匹配，开发须可写，其余员工须只读。").arg(n["name"].toString());
              return false;
            }
            deliveryWorkspace=chosenContext.workspaceId;
          }
          // 未验项是员工自报的数据，禁止交给有写权限的会话。派发仍校验原绑定与设置摘要。
          if ((focused || verifier) && !checkVerifier(chosen,error)) return false;
          // 派发任何任务前检查本地交付环境，未授权独立工作树时仍由原目录锁串行保护。
          if (graph.contains("requirementId")) {
            const auto settings = m_host.chat.agent()->teamSessionSettings(chosen["session"].toString());
            const auto cwd = settings.value("executionCwd").toString();
            const QFileInfo directory(cwd);
            const bool write = settings.value("write").toInt() != 0;
            if (cwd.isEmpty() || !directory.isDir() || !directory.isReadable() || (write && !directory.isWritable())) {
              *error = QStringLiteral("节点“%1”的工作区不可访问，请先检查目录与权限。").arg(n["name"].toString());
              return false;
            }
            QFile marker(cwd + "/.git/pini-parallel-v1");
            if (!webWorkspace.isEmpty()) {
              // 仅接受本次已确认的同一工作区。排除会生成 Git 变更的并行路径和旧目录。
              const auto rootPath = directory.canonicalFilePath();
              const QFileInfo target(rootPath + "/delivery-" + id);
              if (deliveryWorkspace != webWorkspace || rootPath.isEmpty() ||
                  (!webRoot.isEmpty() && rootPath != webRoot) || marker.exists() ||
                  target.exists() || target.isSymLink()) {
                *error = QStringLiteral("本批交付目录已占用或工作区发生变化，未启动。");
                return false;
              }
              webRoot = rootPath;
            }
            if (marker.exists()) {
              if (!QFileInfo(marker).isFile() || QFileInfo(marker).isSymLink() || !marker.open(QIODevice::ReadOnly) ||
                  marker.read(4096) != cwd.toUtf8() || QStandardPaths::findExecutable("git").isEmpty() ||
                  QStandardPaths::findExecutable("ruby").isEmpty()) {
                *error = QStringLiteral("并行环境不可用，请先核对工作树授权、Git 和 Ruby。");
                return false;
              }
              if (write) for (const auto cap : {"git.stage","git.commit","git.merge"}) {
                LocalAssignmentContext allowed;
                if (!context(chosen["assignment"].toString(),chosen["grant"].toString(),
                             chosen["workspace"].toString(),cap,&allowed,error)) return false;
              }
            }
          }
          if (focused) {
            const auto original=find(root,"tasks",source["task"].toString());
            const auto parent=find(root,"graphRuns",source["run"].toString());
            if (parent["project"]!=project || original["workflow"]!=parent["id"] ||
                original["team"]!=expectedTeam || parent.contains("focus")) {
              *error=delivery::versionIssue;
              return false;
            }
            pin=delivery::focus(root,parent,original);
            if (pin["missing"].toArray().isEmpty() || pin["version"].toString().isEmpty()) {
              *error=delivery::versionIssue;
              return false;
            }
            if (!checkDeliverySource(root,original,chosen["workspace"].toString(),error)) return false;
          }
          if (!key.isEmpty()) {
            auto expected = graph["routeBindings"]
                                .toObject()[n["id"].toString()]
                                .toObject();
            if (expected["id"] != chosen["id"] ||
                expected["workspace"] != chosen["workspace"] ||
                expected["settingsDigest"] != chosen["settingsDigest"]) {
              *error =
                  QStringLiteral("节点任职、账号或工作区已变化，请重新确认。");
              return false;
            }
          }
          const auto scope = snapshot["team"].toString();
          if (!team.isEmpty() && team != scope) {
            *error = QStringLiteral("一轮流程不能混用不同团队的任职权限。");
            return false;
          }
          team = scope;
          // 同一员工可能同时承担需求、复审与补验，每个节点都须独立装配。
          const auto nodeId = n["id"].toString();
          const auto nodeScope = skills::nodeKey(project+":"+graph["templateId"].toString(),version,nodeId);
          const auto check = resolveNodeSkills(catalog, chosen, chosenContext, nodeScope,
              plans[nodeId].toObject(), prompt, delivery::reservePrompt(graph,nodeId), error);
          if (!error->isEmpty()) {
            *error = QStringLiteral("节点“%1”技能预检失败：%2").arg(n["name"].toString(), *error);
            return false;
          }
          if (!check["required"].toArray().isEmpty()) scoped[nodeId]=check["required"];
          // 固定预检实际选中的引用，安装或增配技能不会改变进行中批次。正文派发时仍须核对摘要。
          if (!check["accepted"].toArray().isEmpty()) optional[nodeId]=check["accepted"];
          const auto position = find(QJsonObject::fromVariantMap(m_directory.data()),"positions",
                                     chosenContext.execution.positionId);
          const int effort = nodeEffort(n,chosenContext.execution,position["name"].toString(),verifier || focused,error);
          if (!error->isEmpty()) {
            *error = QStringLiteral("节点“%1”%2").arg(n["name"].toString(),*error);
            return false;
          }
          // 同一员工可承担多个节点，配置在预检期间变化时整批重试，不能混用两个版本。
          const auto member = snapshot["member"].toString();
          const QJsonObject defaults{{"execution",snapshot},{"personal",check["personalPins"]},{"binding",chosen["id"]}};
          if (employeeDefaults.contains(member) && employeeDefaults.value(member) != defaults) {
            *error = QStringLiteral("员工配置在预检期间发生变化，请重新确认批次。");
            return false;
          }
          employeeDefaults.insert(member,defaults);
          snapshot["batch"] = QJsonObject{{"binding",chosen["id"]},{"settings",chosen["settingsDigest"]},
              {"personal",check["personalPins"]},{"effort",effort}};
          routes[n["id"].toString()] = chosen["id"];
          snapshots[n["id"].toString()] = snapshot;
        }
        if (team.isEmpty()) {
          *error = QStringLiteral("执行流程至少需要一个已绑定的数字员工节点。");
          return false;
        }
        QSet<QString> incoming;
        for (const auto &e : graph["edges"].toArray())
          incoming.insert(e.toObject()["to"].toString());
        QString start;
        for (const auto &n : graph["nodes"].toArray())
          if (!incoming.contains(n.toObject()["id"].toString()))
            start = n.toObject()["id"].toString();
        QJsonObject run{{"id", id},
                        {"project", project},
                        {"team", team},
                        {"version", version},
                        {"goal", goal.trimmed()},
                        {"graph", graph},
                        {"bindings", routes},
                        {"snapshots", snapshots},
                        {"state", 1},
                        {"detail", ""},
                        {"tokens", QJsonArray{token(start)}},
                        {"forks", QJsonObject{}},
                        {"history", QJsonArray{}},
                        {"createdAt", now()},
                        {"updatedAt", now()}};
        if(!optional.isEmpty())run["optionalSkills"]=optional;
        if(!scoped.isEmpty())run["scopeSkills"]=scoped;
        run["deliveryPolicy"]=1;
        if (!webWorkspace.isEmpty())
          run["localWeb"] = QJsonObject{{"workspace",webWorkspace},{"root",webRoot},{"handoff",1},{"proofs",QJsonObject{}}};
        if (!pin.isEmpty()) {
          run["focus"]=pin;
          // 以服务端原始缺项为准，不让 CLI 自填目标扩大范围。
          run["goal"]=QStringLiteral("仅补验缺项");
        }
        if (!source.isEmpty()) run["evidenceSource"] = source;
        auto runs = root["graphRuns"].toArray();
        runs.append(run);
        root["graphRuns"] = runs;
        if (!source.isEmpty()) {
          // 写入与归属校验同一事务，拒绝过期修订、失效引用和跨项目或跨团队来源。
          const auto origin = delivery::origins(root,project).value(id);
          if (!origin.contains("sourceTask") || origin.contains("sourceLock")) {
            *error = origin.value("sourceLock",QStringLiteral("需求记录不可用")).toString();
            return false;
          }
        }
        root["version"] = 5;
        return true;
      }))
    return {};
  qInfo().noquote() << QStringLiteral(
                           "图流程已启动，批次 %1，项目 %2，发布版本 %3")
                           .arg(id, project)
                           .arg(version);
  return id;
}
bool TeamRuntime::workflowGraphAction(const QString &id, int operation,
                                      const QString &approvalToken) {
  // 操作1暂停、2恢复、3取消、4批准、5拒绝、6重试并行任务、7复验新版。
  const bool ok = commit([&](QJsonObject &root, QString *error) {
    return applyWorkflowGraphAction(root,id,operation,approvalToken,error);
  });
  if (ok && (operation == 3 || operation == 5))
    stopCancelledWorkflows();
  return ok;
}
bool TeamRuntime::applyWorkflowGraphAction(QJsonObject &root,const QString &id,int operation,const QString &approvalToken,QString *error) {

    auto run = find(root, "graphRuns", id);
    const int before = run["state"].toInt();
    if (operation==6)
      return orchestration::retryParallel(root,run,approvalToken,error);
    if (operation == 7)
      return reopenDelivery(root, run, approvalToken, error);
    if (run.isEmpty() || operation < 1 || operation > 5 || before == 4 ||
        before == 5 || before == 6) {
      *error = QStringLiteral("图流程不存在、已结束或操作无效。");
      return false;
    }
    if (operation >= 4) {
      if (before != 1) {
        *error = QStringLiteral("请先恢复流程，再处理节点审批。");
        return false;
      }
      auto tokens = run["tokens"].toArray();
      bool found = false;
      for (qsizetype i = 0; i < tokens.size(); ++i) {
        auto t = tokens[i].toObject();
        if (t["id"] != approvalToken || t["state"] != 2)
          continue;
        found = true;
        if (!confirmDelivery(root,run,t,operation==4,error)) return false;
        if (operation == 5) {
          fail(run,
               QStringLiteral("人工审批拒绝，流程停止，既有任务及产出保留。"));
          history(run, t, 5);
          if (!setGraphControl(root, run, 2, error))
            return false;
        } else {
          history(run, t, 4);
          const auto links =
              exits(run["graph"].toObject(), t["node"].toString());
          t["node"] = links.first().toObject()["to"];
          t["state"] = 0;
          t["task"] = "";
          tokens[i] = t;
        }
        break;
      }
      if (!found) {
        *error = QStringLiteral("审批节点已变化或已处理，未重复放行。");
        return false;
      }
      run["tokens"] = tokens;
    } else {
      if (operation == 1 && before != 1) {
        *error = QStringLiteral("只有执行中的流程可以暂停。");
        return false;
      }
      // 旧版工作台只改控制记录，无就绪节点时图状态仍为运行中。仅兼容这种人工暂停。
      const auto control = find(root, "workflowControls", id);
      const bool legacyPause = before == int(orchestration::GraphRunState::Running) &&
          control["state"] == int(orchestration::WorkflowControl::Paused);
      if (operation != 3 && orchestration::workflowControl(root, id) == int(orchestration::WorkflowControl::Cancelled)) {
        *error = QStringLiteral("已取消批次不能恢复或重新派发，请创建新计划。");
        return false;
      }
      if (operation == 2 && before != 2 && !legacyPause) {
        *error = QStringLiteral(
            "只有已暂停流程可以恢复；未知派发必须先在任务中核对。");
        return false;
      }
      // 只清除本次派发的暂停原因，不覆盖其他令牌的缺证原因。
      if (operation != 1 && before == int(orchestration::GraphRunState::Paused) &&
          (run["detail"].toString().startsWith(accessPausePrefix) ||
           run["detail"].toString().startsWith(delivery::inputLimitPrefix)))
        run["detail"] = "";
      run["state"] = operation == 1 ? 2 : operation == 2 ? 1 : 6;
      // 核对后终止整批，清除批次和控制记录的待办提示，保留原任务的中断原因与回执。
      if (operation == 3 && before == int(orchestration::GraphRunState::Uncertain))
        run["detail"] = "";
      if (!setGraphControl(root, run,
                           operation == 1   ? 1
                           : operation == 2 ? 0
                                            : 2,
                           error))
        return false;
    }
    run["updatedAt"] = now();
    return replace(root, "graphRuns", run);
}
// 终审后的工作区外部修订不属于旧报告的补证。仅按当前人工终审令牌重新派发原只读审核人。
bool TeamRuntime::reopenDelivery(QJsonObject &root, QJsonObject run, const QString &approval, QString *error) {
  const auto graph = run["graph"].toObject();
  auto tokens = run["tokens"].toArray();
  const auto id = run["id"].toString();
  const auto reject = [error](const QString &reason) { *error = reason; return false; };
  if (run["state"] != int(orchestration::GraphRunState::Running) || run.contains("deliveryVerdict") ||
      run.contains("evidenceSource") || orchestration::workflowControl(root, id) != 0)
    return reject(QStringLiteral("当前批次不能重新验收。"));
  for (qsizetype i = 0; i < tokens.size(); ++i) {
    auto t = tokens[i].toObject();
    const auto gate = node(graph, t["node"].toString());
    if (t["id"] != approval || t["state"] != int(orchestration::GraphTokenState::Approval) ||
        !delivery::finalGate(gate) || gate["purpose"] != int(delivery::ApprovalPurpose::Acceptance))
      continue;
    const auto review = delivery::assessment(root, run, t);
    const auto prior = find(root, "tasks", review["task"].toString());
    const auto verifier = delivery::dispatchedNode(run, prior);
    const auto origin = delivery::origins(root, run["project"].toString(), nullptr, run).value(id);
    if (origin.contains("sourceIssue") || origin.contains("sourceLock") ||
        !origin.value("dispatchedTasks").toStringList().contains(prior["id"].toString()) ||
        review["decision"] != int(orchestration::VerificationDecision::Passed) || verifier.isEmpty() ||
        prior.contains("parallel") || !prior.contains("deliveryFiles"))
      return reject(QStringLiteral("原验收版本不可复用，请核对需求和交付来源。"));
    const auto binding = find(root, "bindings", prior["binding"].toString());
    LocalAssignmentContext ctx;
    if (!checkVerifier(binding,error) || !validateBinding(binding,&ctx,error,prior["executionSnapshot"].toObject())) return false;
    if (prior["workspace"] != binding["workspace"] || !matchesExecution(prior["executionSnapshot"].toObject(),ctx.execution))
      return reject(delivery::versionIssue);
    const auto cwd = m_host.chat.agent()->teamSessionSettings(binding["session"].toString()).value("executionCwd").toString();
    const auto files = prior["deliveryFiles"].toObject();
    const auto current = orchestration::fileManifest(cwd,files.keys());
    if (current.isEmpty()) return reject(delivery::versionIssue);
    if (current == files) return reject(QStringLiteral("交付文件没有变化，无需重复复验。"));
    int count = 0;
    for (auto v : root["tasks"].toArray()) {
      const auto task = v.toObject();
      if (task["workflow"] == id) ++count;
      if (task["workspace"] == prior["workspace"] && (task["state"] == 1 || task["state"] == 2 ||
          task["state"] == 3 || task["state"] == 7))
        return reject(QStringLiteral("工作区仍有未结束的任务，请在交付稳定后复验。"));
    }
    if (count >= 64 || run["history"].toArray().size() > 505)
      return reject(QStringLiteral("本批次记录已达上限，请创建新批次。"));
    // 旧审批、会话回复和重复点击不能授权新版本。已汇合分叉必须同步保留父令牌引用。
    history(run,t,int(orchestration::GraphTokenState::Ready),verifier);
    auto fresh = token(verifier,t["context"].toArray(),t["loops"].toObject(),{});
    auto forks = run["forks"].toObject();
    for (const auto &key : forks.keys()) {
      auto fork = forks[key].toObject();
      if (fork["parent"] != approval) continue;
      fork["parent"] = fresh["id"];
      forks[key] = fork;
    }
    tokens[i] = fresh;
    run["tokens"] = tokens;
    run["forks"] = forks;
    run["detail"] = "";
    run["updatedAt"] = now();
    return replace(root,"graphRuns",run);
  }
  return reject(QStringLiteral("原审批已失效，请刷新批次。"));
}

bool TeamRuntime::recheckDelivery(const QString &id, const QString &task, const QString &path, bool reconcileOnly) {
  if (!writable()) return false;
  return commit([&](QJsonObject &root,QString *error){
    auto run = find(root,"graphRuns",id);
    // 单独核对旧失败回执，禁止并发重试落入正常补验、人工输入或工具恢复路径。
    if (reconcileOnly != (run["state"] == 5 && path.isEmpty())) {
      *error = QStringLiteral("当前批次没有可恢复的缺证报告。");
      return false;
    }
    if (!prepareRecheck(root,run,task,path,error)) return false;
    return setGraphControl(root,run,0,error) && replace(root,"graphRuns",run);
  });
}

void TeamRuntime::pumpGraphRuns() {
  pollDeliveryWaits();
  bool active = false;
  for (const auto &v : m_data.value("graphRuns").toArray())
    if (v.toObject()["state"] == 1) {
      active = true;
      break;
    }
  if (!active)
    return;
  // 调度和任务创建同一次锁内保存；进程在任何一处退出也不会留下未登记的派发。
  const auto before = m_data;
  bool needsWrite = false;
  for (const auto &v : before["graphRuns"].toArray()) {
    const auto r = v.toObject();
    if (r["state"] != 1)
      continue;
    for (const auto &t : r["tokens"].toArray()) {
      const auto row = t.toObject();
      if (!row.contains("wait") && (row["state"] == 0 || row["state"] == 1)) {
        needsWrite = true;
        break;
      }
    }
  }
  if (!needsWrite)
    return;
  // 先在内存检查等待任务，避免运行中每秒无变化地重写账本。
  QHash<QString,delivery::web::Observation> observations;
  bool ready = false;
  for (const auto &v : before["graphRuns"].toArray()) {
    const auto r = v.toObject();
    if (r["state"] != 1)
      continue;
    for (const auto &tv : r["tokens"].toArray()) {
      const auto t = tv.toObject();
      if (t.contains("wait")) continue;
      if (t["state"] == 0)
        ready = true;
      if (t["state"] == 1) {
        const auto task = find(before, "tasks", t["task"].toString());
        const int state = task["state"].toInt(-1);
        if (state == 5 && task.value("parallel").toObject()["retryDispatch"]==task["dispatch"]) continue;
        const auto web=r["localWeb"].toObject();
        if (!web.isEmpty() && state==4 && orchestration::workflowControl(before,r["id"].toString())==0) {
          const auto graph=r["graph"].toObject(), n=node(graph,t["node"].toString());
          const bool developer=deliveryPlan::stage(n)==deliveryPlan::Stage::Development;
          if (developer || (deliveryPlan::stage(n)==deliveryPlan::Stage::Acceptance && task["title"]==delivery::web::planTitle)) {
            const auto dev=developer ? task : delivery::web::source(before,r,t["context"].toArray());
            const auto workspace=web["workspace"].toString();
            const auto binding=find(before,"bindings",task["binding"].toString());
            const auto settings=m_host.chat.agent()->teamSessionSettings(binding["session"].toString());
            const auto cwd=QFileInfo(settings.value("executionCwd").toString()).canonicalFilePath();
            LocalAssignmentContext ctx;
            QString issue;
            delivery::web::Observation observed;
            // 实测前后复核开发交付与读写权限。只读验收人的计划不产生写授权。
            if (cwd!=web["root"].toString() || task["workspace"]!=workspace || task.contains("parallel") ||
                delivery::dispatchedNode(r,task)!=n["id"] || !checkDeliverySource(before,dev,workspace,&issue) ||
                !validateBinding(binding,&ctx,&issue,task["executionSnapshot"].toObject()) ||
                !context(binding["assignment"].toString(),binding["grant"].toString(),workspace,"artifact.read",&ctx,&issue) ||
                (!developer && !checkVerifier(binding,&issue))) {
              observed.error=delivery::versionIssue+issue.left(180);
            } else observed=delivery::web::observe(this,r,task,dev);
            if (observed.result.isEmpty() && observed.error.isEmpty()) continue;
            observations.insert(task["id"].toString(),observed);
          }
        }
        if (state < 0 || state >= 4)
          ready = true;
      }
    }
  }
  if (!ready)
    return;
  const bool saved = commit([&](QJsonObject &root, QString *error) {
    auto runs = root["graphRuns"].toArray();
    int budget = 64;
    for (qsizetype ri = 0; ri < runs.size() && budget > 0; ++ri) {
      auto run = runs[ri].toObject();
      if (run["state"] != 1)
        continue;
      const int control =
          orchestration::workflowControl(root, run["id"].toString());
      if (control != 0) {
        run["state"] = control == 1 ? 2 : 6;
        runs[ri] = run;
        continue;
      }
      auto tokens = run["tokens"].toArray();
      auto forks = run["forks"].toObject();
      const auto graph = run["graph"].toObject();
      for (qsizetype ti = 0;
           ti < tokens.size() && budget > 0 && run["state"] == 1; ++ti) {
        auto t = tokens[ti].toObject();
        int state = t["state"].toInt();
        if (t.contains("wait") || state == 2 || state == 3 || state == 4)
          continue;
        --budget;
        if (run["history"].toArray().size() >= 510) {
          fail(run,
               QStringLiteral("流程已达到执行事件数量上限，停止继续派发。"));
          break;
        }
        const auto n = node(graph, t["node"].toString());
        const auto links = exits(graph, t["node"].toString());
        if (state == 1) {
          const auto task = find(root, "tasks", t["task"].toString());
          const int ts = task["state"].toInt(-1);
          if (ts == 0 || ts == 1 || ts == 2 || ts == 3)
            continue;
          if (ts == 7) {
            fail(run,
                 QStringLiteral("任务派发结果未知，保留运行边界，需人工核对。"),
                 7);
            break;
          }
          // 只对标准图中有确切失败回执的纯只读、无工具回合重试一次。检查点和新派发号同锁落盘。
          if (ts==int(TeamTaskState::Failed) && n.contains("deliveryStage") &&
              deliveryPlan::stage(n)!=deliveryPlan::Stage::Development && !task.contains("parallel") &&
              !task.contains("deliveryFiles") && task["checkpoints"].toArray().isEmpty() &&
              !task["run"].toString().isEmpty() && delivery::dispatchedNode(run,task)==n["id"]) {
            const auto binding=find(root,"bindings",task["binding"].toString());
            const auto session=binding["session"].toString();
            const auto execution=task["run"].toString();
            const auto agent=m_host.chat.agent();
            const auto settings=agent->teamSessionSettings(session);
            QString issue;
            LocalAssignmentContext ctx;
            const auto observed=agent->teamRunMetrics(session,{execution}).value(execution);
            if (settings.value("tools",-1).toInt()==0 && !agent->activeSession(session) &&
                observed.value("dispatch").toString()==task["dispatch"].toString() &&
                observed.value("toolObserved").toInt()==0 && observed.value("approvalMs",-1).toLongLong()==0 &&
                agent->teamDispatchRun(session,task["dispatch"].toString())==execution &&
                agent->networkWorkerReport(session,execution).value("state").toInt()==mesh::Failed &&
                agent->executionInfo(session,execution).value("state").toInt()==int(content::TaskState::Failed) &&
                validateBinding(binding,&ctx,&issue,task["executionSnapshot"].toObject()) &&
                matchesExecution(task["executionSnapshot"].toObject(),ctx.execution) && checkVerifier(binding,&issue)) {
              auto retry=task;
              orchestration::requeue(retry);
              if (!replace(root,"tasks",retry)) {
                fail(run,QStringLiteral("无法保存重试检查点，停止派发。"));
                break;
              }
              run["detail"]=QStringLiteral("已核实只读回合失败，保留检查点后重试一次。");
              qInfo()<<"只读任务恢复，批次、任务及原派发号"<<run["id"]<<task["id"]<<task["dispatch"];
              continue;
            }
          }
          // 等待人工重试的分支不取消其他并行任务。
          if (ts == 5 && task.value("parallel").toObject()["retryDispatch"]==task["dispatch"]) continue;
          const auto gap = delivery::collectionSource(root,run,t["node"].toString(),t["context"].toArray());
          if (!gap.isEmpty() && delivery::dispatchedNode(run,gap) == n["id"]) {
            // 前置取证只允许一次。保留原开发为业务依赖，失败时交给独立审核判定缺项。
            const auto next = links.first().toObject()["to"].toString();
            QString issue;
            if (!checkDeliverySource(root,gap,task["workspace"].toString(),&issue)) {
              fail(run,issue);
              break;
            }
            if (ts != 4) {
              history(run,t,5);
              fail(run,QStringLiteral("前置取证执行失败或取消，未自动重放。"));
              break;
            }
            const auto writer = find(root,"bindings",gap["binding"].toString());
            const auto cwd = m_host.chat.agent()->teamSessionSettings(writer["session"].toString())
                                 .value("executionCwd").toString();
            const bool ready = browserRecordReady(cwd,gap,task["id"].toString());
            history(run,t,4,next);
            t["node"] = next;
            t["task"] = "";
            t["state"] = 0;
            tokens[ti] = t;
            run["detail"] = ready ? QStringLiteral("前置取证完成，等待独立验收。")
                                  : QStringLiteral("前置取证仍有缺项，转独立验收核查。");
            qInfo() << "前置取证结束，转独立验收" << run["id"] << task["id"] << ready;
            continue;
          }
          if (!gap.isEmpty()) {
            // 补证只提供验证信号，不取代原报告或成为新业务依赖。失败仍可从原缺项继续补验。
            const auto verifier = delivery::dispatchedNode(run,gap);
            history(run,t,ts == 4 ? 4 : 5,verifier);
            t["node"] = verifier;
            t["task"] = gap["id"];
            t["wait"] = int(delivery::WaitReason::Evidence);
            const auto reader = find(root,"bindings",gap["binding"].toString());
            QString issue;
            if (!checkVerifier(reader,&issue) || !checkDeliverySource(root,gap,task["workspace"].toString(),&issue)) {
              fail(run,issue);
              break;
            }
            const auto cwd = m_host.chat.agent()->teamSessionSettings(reader["session"].toString())
                                 .value("executionCwd").toString();
            const auto prefix = QStringLiteral("evidence/") + task["id"].toString();
            const auto path = prefix + ".json";
            const auto owner = find(root,"tasks",delivery::receipt(gap)["collect"].toString());
            const auto output = owner["result"].toString();
            const auto entry = output.mid(output.lastIndexOf("PINI_OUTPUT=")+12).section('\n',0,0).trimmed();
            const auto digest = ts == 4 ? orchestration::supplementalDigest(cwd,path) : QString{};
            const auto image = digest.isEmpty() ? QString{} : orchestration::supplementalDigest(cwd,prefix+".png");
            const auto proof = QJsonObject{{"record",path},{"recordHash",digest},
                                           {"screenshot",prefix+".png"},{"imageHash",image}};
            // 非 const 下标读取缺失键会插入 null，导致等待令牌无法持久化。
            auto observed = t.value("observed").toArray();
            if (!image.isEmpty() && !observed.contains(digest) && observed.size()<64 &&
                orchestration::browserProofMatches(cwd,proof,gap["deliveryFiles"].toObject(),{entry})) {
              observed.append(digest);
              t["observed"] = observed;
              t.remove("wait");
              t["state"] = 0;
              t["task"] = "";
              t["resumeNote"] = QString::fromUtf8(QJsonDocument(proof).toJson(QJsonDocument::Compact));
              run["detail"] = QStringLiteral("补证文件已核对，等待原验收人独立复验。");
              qInfo() << "自动补证已完成，准备同版复验" << run["id"] << task["id"];
            } else {
              // 只对已正常结束且证据不合规的首次补证重试。按原报告统计，重启也不会重置次数。
              int attempts = 0;
              for (const auto &v : run["history"].toArray()) {
                const auto event = v.toObject();
                if (event["state"] != 1 || event["node"] != n["id"]) continue;
                const auto deps = find(root,"tasks",event["task"].toString())["dependencies"].toArray();
                if (!deps.isEmpty() && deps.last() == gap["id"]) ++attempts;
              }
              if (ts == 4 && attempts == 1 && run["history"].toArray().size()<506 &&
                  t["context"].toArray().size()<62) {
                t.remove("wait");
                t["state"] = 0;
                t["node"] = n["id"];
                t["task"] = "";
                run["detail"] = QStringLiteral("首次取证未取得有效记录，保留原始文件并定向重试一次。");
                qInfo() << "首次补证无效，安排同版重试" << run["id"] << task["id"];
                tokens[ti] = t;
                continue;
              }
              run["detail"] = QStringLiteral("自动补证未生成有效同版记录，请检查取证任务 %1 再补验。").arg(task["id"].toString());
              qWarning() << "自动补证未通过，保留原报告" << run["id"] << task["id"];
            }
            tokens[ti] = t;
            continue;
          }
          if (ts != 4) {
            fail(run, QStringLiteral(
                          "节点任务失败或取消，请查看操作记录；未自动重放。"));
            history(run, t, 5);
            break;
          }
          if (n.contains("deliveryStage") && (task["result"].toString().trimmed().isEmpty() ||
              task["result"]==QStringLiteral("交付回执不完整，请核对原会话。"))) {
            history(run,t,5);
            fail(run,QStringLiteral("本轮成果为空或被截断，未推进交付。"));
            break;
          }
          if (isReplan(run,n,task["dependencies"].toArray())) {
            history(run,t,4);
            fail(run,QStringLiteral("已达到整改上限，重规划建议已保留在任务 %1。确认新方案前不再派发。").arg(task["id"].toString()));
            break;
          }
          if (run.contains("localWeb")) {
            const auto stage=deliveryPlan::stage(n);
            const bool plan=stage==deliveryPlan::Stage::Acceptance && task["title"]==delivery::web::planTitle;
            if (stage==deliveryPlan::Stage::Development || plan) {
              const auto taskId=task["id"].toString();
              if (!observations.contains(taskId)) continue;
              const auto observed=observations.value(taskId);
              if (!observed.error.isEmpty()) {
                if (plan && observed.invalidPlan && run["history"].toArray().size()<506 &&
                    delivery::web::rejectedPlan(root,run,t).isEmpty()) {
                  // 仅纠正尚未执行的计划，保留原依赖和失败事件，不消费新的浏览器补验次数。
                  history(run,t,5,n["id"].toString());
                  t["task"]="";
                  t["state"]=0;
                  tokens[ti]=t;
                  run["detail"]=QStringLiteral("浏览器未启动，已退回原验收人修正一次。")+observed.error;
                  continue;
                }
                history(run,t,5);
                fail(run,observed.error);
                break;
              }
              auto web=run["localWeb"].toObject(), proofs=web["proofs"].toObject();
              proofs[taskId]=observed.result;
              web["proofs"]=proofs;
              run["localWeb"]=web;
              if (plan) {
                // 操作计划不属于业务交付，也不改变验收的原始前置版本。
                history(run,t,4,n["id"].toString());
                t["task"]="";
                t["state"]=0;
                tokens[ti]=t;
                run["detail"]=QStringLiteral("已完成独立浏览器操作，等待验收人核对原始证据。");
                continue;
              }
            } else if (stage==deliveryPlan::Stage::Acceptance && delivery::receipt(task)["decision"]==1) {
              const auto proof=delivery::web::independent(root,run,t);
              const auto dev=delivery::web::source(root,run,t["context"].toArray());
              if (proof.isEmpty() || delivery::receipt(task)["browser"]!=proof ||
                  task["deliveryFiles"]!=dev["deliveryFiles"] ||
                  !orchestration::browserProofMatches(run["localWeb"].toObject()["root"].toString(),proof,
                      dev["deliveryFiles"].toObject(),{delivery::web::folder(run)+"/index.html"},
                      orchestration::ProofUse::HostAcceptance)) {
                history(run,t,5);
                fail(run,QStringLiteral("终验未引用本轮独立浏览器实测，或交付已变化。"));
                break;
              }
            }
          }
          auto context = t["context"].toArray();
          context = appendUnique(context, QJsonArray{t["task"]});
          t["context"] = context;
          // 先校验本轮回执再推进，返工和补验仍使用原批次、需求修订和冻结的任职。
          const auto normal = links.first().toObject()["to"].toString();
          // 严格网页流程即使漏报入口也不能静默降级。没有可核对的成果版本，不派发写入补证。
          if (deliveryPlan::stage(n)==deliveryPlan::Stage::Development &&
              n["deliveryMode"]==int(deliveryPlan::Mode::Browser)) {
            const auto result=task["result"].toString().trimmed();
            const auto line=result.section('\n',-2,-2);
            const auto entry=line.mid(12).trimmed();
            if (!line.startsWith("PINI_OUTPUT=") || !result.section('\n',-1).startsWith("PINI_EVIDENCE=") ||
                entry.section('/',-1).compare("index.html",Qt::CaseInsensitive)!=0 ||
                !task["deliveryFiles"].toObject().contains(entry) || task.contains("parallel")) {
              history(run,t,5);
              fail(run,QStringLiteral("网页交付缺少可核对的入口与本版文件清单，未进入验收。"));
              break;
            }
          }
          // 限定直达独立验收的非并行交付，禁止将旧版、补验或条件分支当成新开发。
          if (!run.contains("localWeb") && delivery::browserPreflight(n) && run.value("deliveryPolicy") == 1 && !run.contains("focus") && !run.contains("evidenceSource") &&
              !task.contains("parallel") && task.contains("deliveryFiles") && links.size() == 1 &&
              !delivery::cycleCheck(graph,n["id"].toString()) && delivery::cycleCheck(graph,normal) &&
              delivery::receipt(task)["preflight"] == 1 && run["history"].toArray().size()<504 &&
              context.size()<62) {
            const auto result = task["result"].toString().trimmed();
            const auto line = result.section('\n',-2,-2);
            const auto entry = line.mid(12).trimmed();
            const auto writer = find(root,"bindings",task["binding"].toString());
            const auto reader = find(root,"bindings",run["bindings"].toObject()[normal].toString());
            const auto settings = m_host.chat.agent()->teamSessionSettings(writer["session"].toString());
            LocalAssignmentContext allowed;
            QString issue;
            // 为后续验收保留任务额度，容量不足仍按原路径独立审核。
            int used = 0;
            for (const auto &v : root["tasks"].toArray())
              if (v.toObject()["workflow"] == run["id"]) ++used;
            if (used < 63 && line.startsWith("PINI_OUTPUT=") && result.section('\n',-1).startsWith("PINI_EVIDENCE=") &&
                entry.section('/',-1).compare("index.html",Qt::CaseInsensitive)==0 &&
                task["deliveryFiles"].toObject().contains(entry) && settings.value("write").toInt()==1 &&
                reader["workspace"] == writer["workspace"] && checkVerifier(reader,&issue) &&
                checkDeliverySource(root,task,writer["workspace"].toString(),&issue) &&
                this->context(writer["assignment"].toString(),writer["grant"].toString(),
                              writer["workspace"].toString(),"artifact.write",&allowed,&issue) &&
                !browserRecordReady(settings.value("executionCwd").toString(),task,task["id"].toString())) {
              history(run,t,4,n["id"].toString());
              t["task"] = "";
              t["state"] = 0;
              tokens[ti] = t;
              run["detail"] = QStringLiteral("验收前缺少有效实测，已派回原开发者同版取证。");
              qInfo() << "验收前自动派回取证" << run["id"] << task["id"];
              continue;
            }
          }
          const auto route = delivery::advanceCheck(root,run,t,task,normal);
          // 缺证只挂起本令牌，不取消其他分支，也不在下一次心跳重复执行。
          // 只有跨节点派回开发才需要写权限。同一验收人补证始终保持只读。
          if (route.wait == delivery::WaitReason::None && route.error.isEmpty() && route.next != normal &&
              route.next != n["id"].toString() &&
              delivery::receipt(task)["decision"] == int(orchestration::VerificationDecision::Missing)) {
            const auto writer = find(root,"bindings",run["bindings"].toObject()[route.next].toString());
            const auto reader = find(root,"bindings",task["binding"].toString());
            LocalAssignmentContext allowed;
            QString issue;
            if (!checkVerifier(reader,&issue) || !checkDeliverySource(root,task,writer["workspace"].toString(),&issue) ||
                !validateBinding(writer,&allowed,&issue,run["snapshots"].toObject()[route.next].toObject()) ||
                m_host.chat.agent()->teamSessionSettings(writer["session"].toString()).value("write").toInt()!=1 ||
                !this->context(writer["assignment"].toString(),writer["grant"].toString(),writer["workspace"].toString(),
                         "artifact.write",&allowed,&issue)) {
              t["wait"] = int(delivery::WaitReason::Evidence);
              tokens[ti] = t;
              run["detail"] = QStringLiteral("原版本或取证授权不可用，等待补证。") + issue.left(200);
              continue;
            }
            run["detail"] = QStringLiteral("已将缺失的浏览器证据派回原开发节点，交付文件保持不变。");
            qInfo() << "自动派回取证" << run["id"] << task["id"] << route.next;
          }
          if (route.wait != delivery::WaitReason::None) {
            t["wait"] = int(route.wait);
            tokens[ti] = t;
            run["detail"] = route.error;
            continue;
          }
          if (!route.error.isEmpty()) {
            history(run,t,5);
            const auto gate=node(graph,normal);
            if (gate["purpose"]==int(delivery::ApprovalPurpose::Automatic)) {
              t["node"]=normal;
              t["task"]="";
              history(run,t,5);
              fail(run,QStringLiteral("自动拒绝：%1").arg(route.error));
            } else fail(run,route.error);
            break;
          }
          if (route.replan) {
            history(run,t,0,route.next);
            t["task"]="";
            t["node"]=route.next;
            t["state"]=0;
            tokens[ti]=t;
            run["detail"]=QStringLiteral("已达到整改上限，需求负责人正在只读重规划。");
            continue;
          }
          if (route.next!=normal && delivery::receipt(task)["decision"]==int(orchestration::VerificationDecision::Rework)) {
            run["detail"]=QStringLiteral("审核退回，已将原报告和整改要求交给%1。").arg(node(graph,route.next)["name"].toString());
            qInfo()<<"定向返工，批次、审核任务和责任节点"<<run["id"]<<task["id"]<<route.next;
          } else if (n.contains("deliveryStage") && route.next==normal) run["detail"]="";
          history(run,t,4,route.next==normal ? QString{} : route.next);
          t["task"] = "";
          t["node"] = route.next;
          t["state"] = 0;
          tokens[ti] = t;
          continue;
        }
        const auto frames = t["frames"].toArray();
        if (workflow::join(t, ti, tokens, forks))
          continue;
        QString next;
        const int kind = n["kind"].toInt();
        if (kind == 1) {
          // 人工等待期间可能已有新修订。派发前再次核对，不能让补证任务落到新版。
          QVariantMap origin;
          if (run.contains("evidenceSource")) {
            origin = delivery::origins(root,run["project"].toString()).value(run["id"].toString());
            if (!origin.contains("sourceTask") || origin.contains("sourceLock")) {
              fail(run,origin.value("sourceLock",QStringLiteral("需求记录不可用")).toString());
              break;
            }
          }
          if (!gatesSatisfied(root,run,n,t["context"].toArray())) {
            fail(run,QStringLiteral("缺少本轮已通过的前置评审，未派发下游任务。"));
            break;
          }
          int taskCount = 0;
          for (const auto &v : root["tasks"].toArray())
            if (v.toObject()["workflow"] == run["id"])
              ++taskCount;
          if (taskCount >= 64) {
            fail(run, QStringLiteral(
                          "单批次已达64项 Agent 任务上限，未创建更多任务。"));
            break;
          }
          QString error;
          auto instructions = deliveryPrompt(run["goal"].toString(), n,
              graph.contains("requirementId") || run.contains("evidenceSource"),
              run.contains("focus"), delivery::cycleCheck(graph,n["id"].toString()));
          const auto gap = delivery::collectionSource(root,run,n["id"].toString(),t["context"].toArray());
          const bool replanning=isReplan(run,n,t["context"].toArray());
          const bool planning=run.contains("localWeb") && deliveryPlan::stage(n)==deliveryPlan::Stage::Acceptance &&
              delivery::web::independent(root,run,t).isEmpty();
          if (run.contains("localWeb")) {
            instructions.replace(QStringLiteral("工作区根目录 index.html"),QStringLiteral("本批交付目录 index.html"));
            if (planning) instructions=QStringLiteral("独立验收第一步，依据本轮交付和评审结论制定真实界面操作计划。\n")+run["goal"].toString();
          }
          if (planning) {
            const auto issue=delivery::web::rejectedPlan(root,run,t);
            if (!issue.isEmpty()) instructions+=QStringLiteral("\n原计划未执行，请重新提交完整计划，仅可修正一次。")+issue;
          }
          if (replanning) {
            instructions=QStringLiteral("只读重规划。基于本轮目标和连续两次返工后的失败记录，归纳根因、修改范围、责任岗位、"
                "需用户裁决的冲突和可验证的下一步。仅提出建议，禁止执行原任务、修改文件、变更授权、发布或代签。");
          } else if (!gap.isEmpty() && delivery::dispatchedNode(run,gap) == n["id"]) {
            instructions = QStringLiteral("验收前同版取证，仅补充原任务 %1 的实测。按原节点允许的范围操作，"
                "禁止修改实现、覆盖旧证据、安装、联网、提交、发布或代替验收。"
                "使用独立临时浏览器配置、调试管道并关闭网络，完成后退出。沙箱受限时仅申请单次工具审批，"
                "拒绝后停止并如实说明。按下文新任务路径保存 PNG 和 JSON。").arg(gap["id"].toString());
          } else if (!gap.isEmpty()) {
            // 责任人只能补录证据，原需求和开发指令不能重新触发一次制作。
            instructions = QStringLiteral("同版补证。若已有失败记录，先读原因并复用已有取证脚本，改用本任务新路径，保留前次失败记录。若隔离 Chrome 启动被沙箱拒绝或 SIGABRT，请通过正常工具审批单独申请执行取证脚本的单次授权，说明用途，禁止永久授权或绕过拒绝。必须使用独立临时配置、调试管道、禁用网络、结束关闭浏览器。仅核对报告 %1 的 missing 项，原任务 %2。禁止修改交付文件、覆盖旧证据、安装、联网、提交、发布或代替审核。仅在原有授权范围内对本地入口重新实测，工具受限时如实报告。按下文指定路径新增截图和 JSON。")
                              .arg(gap["id"].toString(),delivery::receipt(gap)["collect"].toString());
          } else if (!planning) instructions += delivery::cyclePrompt(root,run,t);
          // 恢复到排队之间可能发生撤权、工作区切换或替换文件，派发前复查。
          if (t.contains("resumeNote")) {
            const auto prior = find(root,"tasks",t["context"].toArray().last().toString());
            const auto binding = find(root,"bindings",prior["binding"].toString());
            if (!checkVerifier(binding,&error) ||
                !checkDeliverySource(root,prior,prior["workspace"].toString(),&error)) {
              fail(run,error);
              break;
            }
          }
          auto task = taskRecord(
              {{"binding", run["bindings"].toObject()[n["id"].toString()]},
               {"title", planning ? delivery::web::planTitle : replanning ? QStringLiteral("整改超限 · 只读重规划") : gap.isEmpty() ? n["name"].toString() : QStringLiteral("同版补证 · ") + n["name"].toString().left(100)},
               {"prompt", instructions},
               {"dependencies", t["context"]},
               {"run", run["id"]},
               {"kind", 1}},
              root, &error,true,run["snapshots"].toObject()[n["id"].toString()].toObject());
          // 仅在尚未创建任务时保留就绪令牌。人工恢复后仍走完整绑定、权限与快照校验。
          if (task.isEmpty()) {
            const auto bindingId = run["bindings"].toObject().value(n["id"].toString()).toString();
            const auto binding = find(root, "bindings", bindingId);
            const auto session = binding["session"].toString();
            if (binding["state"] == 1 && !session.isEmpty() &&
                m_host.chat.agent()->teamSessionSettings(session).value("fullAccess").toInt() == 1) {
              run["state"] = int(orchestration::GraphRunState::Paused);
              run["detail"] = accessPausePrefix + n["name"].toString() +
                  QStringLiteral("。请在会话执行设置中恢复原绑定权限，再恢复流程。");
              QString reason;
              if (!setGraphControl(root, run, int(orchestration::WorkflowControl::Paused), &reason))
                fail(run, reason);
              else
                qInfo() << "流程派发因专属会话权限冲突暂停，批次" << run["id"] << "节点" << n["id"];
              break;
            }
          }
          // 老批次或未分配技能时不能隐式创建空字段，否则严格快照校验会拒绝派发。
          const auto pins = run.value("scopeSkills").toObject().value(n["id"].toString()).toArray();
          if(!task.isEmpty()&&!pins.isEmpty())task["scopeSkills"]=pins;
          if (task.isEmpty() ||
              task["executionSnapshot"] !=
                  run["snapshots"].toObject()[n["id"].toString()]) {
            fail(run,
                 error.isEmpty()
                     ? QStringLiteral(
                           "员工模型或技能配置已变化，请创建新批次重新确认。")
                     : error);
            break;
          }
          if (find(root, "workflowControls", run["id"].toString()).isEmpty() &&
              root["workflowControls"].toArray().size() >= 256) {
            fail(run, QStringLiteral("批次控制记录已达上限，未创建任务。"));
            break;
          }
          const auto requirement = origin.isEmpty() ? graph["requirementId"].toString()
                                                     : origin.value("requirementId").toString();
          const auto revision = origin.isEmpty() ? graph["requirementVersion"].toInt()
                                                  : origin.value("requirementVersion").toInt();
          const bool linked = !requirement.isEmpty() && revision > 0 &&
              (!origin.isEmpty() || run["id"] == routes::runKey(run["project"].toString(),requirement,revision));
          // 先按待办状态关联需求，再在本次事务中排队，避免已派发任务补挂归属。
          task["state"] = linked ? 0 : 1;
          auto tasks = root["tasks"].toArray();
          tasks.append(task);
          root["tasks"] = tasks;
          if (find(root, "workflowControls", run["id"].toString()).isEmpty()) {
            QString controlError;
            if (!setGraphControl(root, run, 0, &controlError)) {
              fail(run, controlError);
              break;
            }
          }
          if (t.contains("resumeNote")) {
            t.remove("resumeNote");
            run["detail"] = "";
          }
          t["task"] = task["id"];
          t["state"] = 1;
          history(run, t, 1);
          if (!find(root, "projectTasks", run["id"].toString())
                   .contains("id")) {
            QJsonObject logical{
                {"id", run["id"]},
                {"name", run["goal"].toString().section('\n', 0, 0).left(120)},
                {"project", run["project"]},
                {"team", run["team"]},
                {"workflows", QJsonArray{run["id"]}},
                {"current", run["id"]}};
            if (linked) {
              logical["requirement"] = requirement;
              logical["requirementVersion"] = revision;
            }
            if (!orchestration::organizeProjectTask(root, logical, &error)) {
              fail(run, error);
              task["state"] = 6;
              tasks[tasks.size() - 1] = task;
              root["tasks"] = tasks;
            }
          }
          if (linked && task["state"] == 0) {
            task["state"] = 1;
            tasks[tasks.size() - 1] = task;
            root["tasks"] = tasks;
          }
        } else if (kind == 5) {
          t["state"] = 2;
          history(run, t, 2);
          // 只有用户在发布时显式指定的终点能自动验收，禁止借此执行下游工具或扩大授权。
          if (n["purpose"]==int(delivery::ApprovalPurpose::Automatic)) {
            QString reason;
            if (confirmDelivery(root,run,t,true,&reason)) {
              history(run,t,4);
              next=links.first().toObject()["to"].toString();
            } else {
              history(run,t,5);
              fail(run,QStringLiteral("自动拒绝：%1").arg(reason));
              break;
            }
          }
        } else if (kind == 6) {
          if (!frames.isEmpty()) {
            fail(run, QStringLiteral("并行分支提前结束且未汇合，停止流程。"));
            break;
          }
          t["state"] = 3;
          history(run, t, 4);
        } else if (kind == 2) {
          const auto context = t["context"].toArray();
          QString error;
          if (context.isEmpty()) {
            fail(run, QStringLiteral("条件节点没有前序任务结果。"));
            break;
          }
          const auto output = orchestration::graphOutput(
              find(root, "tasks", context.last().toString())["result"]
                  .toString(),
              &error);
          if (!error.isEmpty()) {
            fail(run, error);
            break;
          }
          next = workflow::branch(links, output, &error);
          if (!error.isEmpty()) {
            fail(run, error);
            break;
          }
          history(run, t, 4, next);
        } else if (kind == 4) {
          next = workflow::loop(n, links, t);
          history(run, t, 4, next);
        } else if (kind == 3) {
          QString error;
          if (!workflow::fork(n, links, t, tokens, forks, &error)) {
            fail(run, error);
            break;
          }
          history(run, t, 4);
        }
        if (!next.isEmpty()) {
          t["node"] = next;
          t["state"] = 0;
          t["task"] = "";
        }
        tokens[ti] = t;
      }
      bool all = true;
      for (const auto &v : tokens)
        if (v.toObject()["state"] != 3)
          all = false;
      if (all && run["state"] == 1) {
        run["state"] = 4;
        run["detail"] = QStringLiteral("所有流程节点已完成。");
      }
      // 第一项任务入账前已预留控制记录，因此终止时不会因容量不足放任其他分支继续。
      if (run["state"] == 5 || run["state"] == 7) {
        QString controlError;
        setGraphControl(root, run, run["state"] == 5 ? 2 : 1, &controlError);
      }
      run["tokens"] = tokens;
      run["forks"] = forks;
      run["updatedAt"] = now();
      runs[ri] = run;
    }
    root["graphRuns"] = runs;
    if (!orchestration::validGraphRuns(root)) {
      *error = QStringLiteral("图运行令牌或快照校验失败，未继续派发。");
      return false;
    }
    if (!orchestration::validWorkflowControls(root)) {
      *error = QStringLiteral("图批次控制记录校验失败，未继续派发。");
      return false;
    }
    if (!orchestration::validProjectTasks(root)) {
      *error = QStringLiteral("图项目任务归属校验失败，未继续派发。");
      return false;
    }
    return true;
  });
  if (!saved && property("graphLastError").toString() != m_error) {
    setProperty("graphLastError", m_error);
    qWarning().noquote()
        << QStringLiteral("图流程调度保存失败：%1").arg(m_error);
  } else if (saved)
    setProperty("graphLastError", QString{});
}
} // namespace exagent::teams
